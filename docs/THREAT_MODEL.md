# NoRegret — Threat model

Hooks that actively manage liquidity hold everyone's money in one contract, so they are high-value targets
(Bunni lost ~$8.4M in 2025). NoRegret's design goal is that **the people who steer the capital (curators) can never
touch it, and the people who own it (depositors) can always leave**.

## Actors and powers

| Actor | Can | Cannot |
|---|---|---|
| Depositor | deposit (oracle-priced), withdraw in kind at any time | influence ranges, fees or allocations |
| Curator (EOA, multisig, AI agent key) | `proposeRange(id, lower, upper, feeVote)` within its mandate; `retire(id)` | move, borrow or redirect any token; act on another curator's slot; change the benchmark |
| Keeper (anyone) | `rollEpoch()` when due; earns `keeperFeeBps` of fees collected at that roll | choose *what* the roll does (fully determined by state + oracle) |
| Owner (deployer) | `initializePool` once; pause **deposits** | pause withdrawals, change the oracle, change any parameter, move funds |
| Oracle pusher (testnet MockOracle only) | post prices | anything else (see "Oracle trust" below) |

There is no proxy, no `delegatecall` to untrusted code (only to our own immutable linked libraries), no
`tx.origin`, no admin withdrawal path.

## Attacks, defences and the tests that prove them

| # | Attack | Defence | Test |
|---|---|---|---|
| 1 | Curator (or anyone) pumps spot right before the roll to inflate a score or skew the redeploy | Scores are valued at the **oracle** price, never spot; `rollEpoch` and `deposit` revert if `|spotTick − oracleTick| > maxRollDeviationTicks` | `test_roll_reverts_when_spot_manipulated`, `test_score_ignores_spot_within_guard` |
| 2 | Curator tries to move funds | No such function exists; curators only write ranges/fee votes; performance fees are paid in **shares** | `test_curator_cannot_withdraw_or_transfer`, `invariant_curators_hold_no_tokens` |
| 3 | Hostile curators (or a dead oracle) trap depositors | Withdraw is in-kind, pro-rata from every slice + idle, reads **no price**, cannot be paused | `test_withdraw_works_with_hostile_curators_and_dead_oracle`, `invariant_withdraw_always_succeeds` |
| 4 | Wash trading through one's own narrow range to farm fees / performance fees | The wash trader pays the full fee on every trade; their slice earns only part of it; the curator only gets `perfFeeBps` of the excess; `clip` and `cap` bound the weight gain | `test_wash_trading_costs_attacker_more_than_gain` (attacker spent ~10x what it earned) |
| 5 | Sybil curators | Max 8 slots, optional bond (`minBondShares`), newcomers start at the minimum weight and get only the trial floor; the cap bounds any one slot | `test_sybil_bounded_by_floor_and_cap` |
| 6 | First-depositor share inflation | Virtual shares/assets offset (1e3), minimum first deposit, NAV ignores loose ERC-20 transfers (only positions + ERC-6909 claims count) | `test_first_depositor_inflation` |
| 7 | Reentrancy through token callbacks | Transient-storage `nonReentrant` on every state-changing entry point; CEI (shares burned before the unlock) | `test_reentrancy_blocked` |
| 8 | Callback abuse (calling `unlockCallback` / hook callbacks directly) | `onlyPoolManager`; the PoolManager only calls `unlockCallback` on the contract that called `unlock` | `test_callbacks_onlyPoolManager`, `test_beforeSwap_onlyPoolManager` |
| 9 | Foreign pools attaching the hook to reuse its state | `beforeInitialize` always reverts; v4 skips it only when the hook itself initialises (in `initializePool`) | `test_foreignPoolCannotUseHook` |
| 10 | Rounding drift / free value | All share maths rounds in the vault's favour (deposit shares down, withdraw liquidity down) | `testFuzz_depositWithdraw_neverProfits`, `invariant_nav_matches_independent_recomputation` |
| 11 | Accounting desync between hook and PoolManager | Every slice is exactly one salted position; idle is ERC-6909 claims; rolls/withdrawals settle **net** deltas so `unlock` would revert on any mismatch | `invariant_positions_reconcile`, `invariant_weights_and_allocs_sum_to_one` |

## Residual risks (stated honestly)

- **Oracle trust.** Valuations (deposits, scores, performance fees) are only as good as the oracle. On testnet we use
  `MockOracle` with an admin price pusher: a malicious pusher could misprice deposits (bounded by the spot-deviation
  guard, since spot must agree within `maxDepositDeviationTicks`). Withdrawals never depend on it. Mainnet should use
  `ChainlinkOracleAdapter` (or a TWAP + Chainlink combination).
- **Roll sandwich within the guard.** A keeper can nudge spot by up to `maxRollDeviationTicks` before rolling so that
  liquidity is re-added at a slightly worse price, then back-run. The loss is bounded by the guard width and the
  attacker pays swap fees both ways; a tighter guard or a commit-reveal keeper reduces it further.
- **Inventory drift.** Rebalances do not swap, so after large moves some inventory stays idle (counted in NAV, reused
  next epoch). This is a performance drag, not a safety issue.
- **Fee-on-transfer / rebasing tokens and native ETH** are not supported.
- **Third-party LPs** may add liquidity to the pool; this only dilutes fees and is harmless to the vault.
- **No external audit.** This is hackathon code.
