# NoRegret — the pool that learns who should manage it

[![CI](https://github.com/avishrakshe/NoRegret/actions/workflows/test.yml/badge.svg)](https://github.com/avishrakshe/NoRegret/actions/workflows/test.yml)
![tests](https://img.shields.io/badge/tests-101%20passing-34e7ff)
![coverage](https://img.shields.io/badge/src%20coverage-98.8%25%20lines-8b6bff)
![chain](https://img.shields.io/badge/Unichain%20Sepolia-1301-ff4fd8)
![UHI11](https://img.shields.io/badge/UHI11-Curated%20Liquidity-eef0ff)

**Depositors put tokens into one Uniswap v4 pool. Several curators — humans or AI agents — each manage a slice of
that pool's liquidity. Every epoch the hook scores each slice against simply holding the tokens, priced by an oracle,
and moves capital toward the curators who actually make LPs money, using the Hedge online-learning rule, which has a
provable regret bound against the best curator in hindsight. Curators never touch funds: they can only submit ranges.**

## The problem

Curated vaults are one of the fastest-growing parts of DeFi, but a depositor cannot verify whether a curator is
skilled: track records come from different pools, periods and fee tiers. LP managers on Uniswap are
one-manager-per-vault with no on-chain proof of performance, and the manager usually has custody-like power over funds.

## The mechanism (three ideas)

1. **All curators run inside the same pool, so the comparison is fair.** v4 positions are keyed by
   `(owner, tickLower, tickUpper, salt)`. The hook owns all vault liquidity and gives curator *i* its own `salt = i`, so
   every curator has a real, separate position in the same pool and faces identical order flow, arbitrage and
   volatility. It is a controlled experiment, not a cross-pool comparison.
2. **Each slice is scored against holding, at the oracle price.** `score = (V_end + fees − V_hodl) / V_start`, all at
   the **oracle** price, never spot. Fees come exactly from v4 (`modifyLiquidity` returns `feesAccrued`). The swap path
   does no tracking at all; scoring happens once per epoch.
3. **Capital moves with Hedge.** `w_i ← w_i · exp(η · clip(score_i))`, then `alloc = clamp(λ·w, floor, cap)`. The floor
   gives newcomers a trial slice, the cap stops anyone dominating, and **curator 0 is always a passive full-range
   benchmark**. Regret vs the best curator is `O(√(T ln N))` — with honest caveats in [docs/MATH.md](docs/MATH.md).

```mermaid
flowchart LR
  D[Depositors] -->|deposit @ oracle NAV<br/>withdraw in kind, any time| H
  C[Curators / AI agents] -->|proposeRange only| H
  K[Anyone] -->|rollEpoch| H
  subgraph H[NoRegretHook = hook + nrLP vault]
    S0[slice 0: passive full range]:::s
    S1[slice 1, salt=1]:::s
    S2[slice 2, salt=2]:::s
  end
  H -->|score vs hodl @ oracle → Hedge → redeploy<br/>one unlock, net settlement| PM[(v4 PoolManager)]
  T[Traders] -->|swap · curated fee via beforeSwap| PM
  classDef s fill:#1b1d33,stroke:#8b6bff,color:#eef0ff
```

Curators can be an EOA, a multisig or an **AI agent key** (we run a Claude-powered one). Because the key can only
submit a range, this is agent spend-control taken to its limit: **the agent can spend nothing.**

## Results (backtest against the real v4 PoolManager)

`test/Simulation.t.sol`: 64 one-day epochs. The market trends for 32 days (random walk with drift in log-price), then
turns mean-reverting with higher volatility. Noise traders generate fees, an arbitrageur keeps the pool on the oracle,
an external market maker provides depth, and four curators compete in the same pool.

![allocation](sim/charts/allocation.svg)
![excess](sim/charts/excess.svg)

| Cumulative excess return vs holding (64 epochs) | |
|---|---|
| **NoRegret** | **+1.65%** |
| Passive full-range only | −0.06% |
| Equal-weight across curators | −0.32% |
| Best single curator in hindsight ("Trend jumper") | +2.27% |
| Mean-reversion / Momentum | −2.84% / −0.66% |

**Honest interpretation** (raw numbers: [`sim/out/summary.json`](sim/out/summary.json), [`sim/out/epochs.csv`](sim/out/epochs.csv)):
- **Trend phase:** every curator lost to holding (LVR > fees). NoRegret kept the bulk in the passive benchmark (best
  in that regime, −0.18%) but paid for the 4% trial floors on the losers: −1.24%.
- **After the switch** mean reversion became the winner (+5.77% in that regime) and Hedge moved capital to it within
  ~16 epochs (to the 70% cap); NoRegret earned +2.89% in the regime.
- **The curator we designed to be bad was the best in hindsight**: its overshooting narrow range sat out of the market
  during the trend and earned concentrated fees afterwards. You can't judge skill in advance — that is the point.
  NoRegret measured it and finished **0.62% behind the best in hindsight**, ahead of passive, equal-weight and two of
  the four curators, without knowing any of this in advance.
- **Limitations seen in the sim:** NAV ended at 0.963× the value of holding the initial tokens (LPing in a 2.5× trend
  costs IL). Idle inventory averaged 5.2% of NAV (max 29%) because rebalancing swaps are deliberately bounded.
  Per-regime numbers and parameters (η = 150, clip 5%, floor 4%, cap 70%) are in the summary. Reproduce:
  `forge test --match-contract SimulationTest && node sim/plot.mjs`.

## UHI11 theme mapping

| UHI11 bullet | NoRegret feature |
|---|---|
| Vault-managed / token-gated modules where curators control strategy parameters and LP access | One hook-vault; curators control only `(range, fee vote)` under an on-chain mandate (width, centring vs oracle, cooldown, fee bounds); bond in vault shares; max 8 slots |
| Curated LP networks where depositors follow professional managers (copy-trading for liquidity) | Depositors hold one share token and automatically follow the best managers; capital allocation *is* the follow signal |
| Auto-rebalancing from off-chain signals, oracle triggers or ML models | Permissionless `rollEpoch` rebalances every slice from oracle-priced scores; curators are bots/LLM agents ([agents/](agents)) |
| Performance fees, strategy backtesting, seamless migration between strategies | HWM performance fee paid in shares; Foundry backtest + charts; a curator changes strategy by proposing a new range, capital migrates between curators every epoch with no withdraw/redeposit |
| **Reputation-weighted curation where top performers gain AUM** | **The core:** Hedge weights are an on-chain, manipulation-resistant reputation, and allocation follows them |

## Uniswap v4 features used

| Feature | Where |
|---|---|
| Hook permissions (only `beforeInitialize`, `beforeSwap`) | [`NoRegretHook.sol#L127`](src/NoRegretHook.sol#L127) |
| `beforeInitialize` always reverts + v4 `noSelfCall` ⇒ single pool created by the hook | [`#L134`](src/NoRegretHook.sol#L134), [`#L185`](src/NoRegretHook.sol#L185) |
| Dynamic-fee pool + `OVERRIDE_FEE_FLAG` (curated fee, one SLOAD) | [`#L166`](src/NoRegretHook.sol#L166), [`#L146`](src/NoRegretHook.sol#L146) |
| Position **salts** — one real position per curator | [`SliceLib.sol#L60`](src/libraries/SliceLib.sol#L60), [`#L266`](src/libraries/SliceLib.sol#L266) |
| `modifyLiquidity` → `feesAccrued` for exact scoring | [`SliceLib.sol#L59`](src/libraries/SliceLib.sol#L59) |
| Flash accounting: one `unlock` per roll, **net** settlement | [`NoRegretHook.sol#L342`](src/NoRegretHook.sol#L342), [`#L346`](src/NoRegretHook.sol#L346), [`#L556`](src/NoRegretHook.sol#L556) |
| **ERC-6909 claims** as the idle buffer (`mint`/`burn`) | [`#L364`](src/NoRegretHook.sol#L364), [`#L557`](src/NoRegretHook.sol#L557) |
| Hook self-swap inside the unlock for inventory rebalancing (skips its own fee hook) | [`SliceLib.sol#L225`](src/libraries/SliceLib.sol#L225) |
| `StateLibrary.getPositionInfo` / `getFeeGrowthInside` (uncollected fees in NAV) | [`SliceLib.sol#L319`](src/libraries/SliceLib.sol#L319) |
| HookMiner + CREATE2 deployment | [`script/01_DeployNoRegret.s.sol`](script/01_DeployNoRegret.s.sol) |
| Permit2 (`permitTransferFrom` batch) deposits | [`src/periphery/NoRegretRouter.sol`](src/periphery/NoRegretRouter.sol) |
| StateView (agents), PoolSwapTest / PoolModifyLiquidityTest (testnet flow), PositionManager (tests) | [`agents/src/common.ts`](agents/src/common.ts), [`test/`](test) |

Built on `uniswapfoundation/v4-template`, `OpenZeppelin/uniswap-hooks` (`BaseHook`), `Vectorized/solady`.

## Security

Full table: [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md). Every row has a test:

| Attack | Defence |
|---|---|
| Spot manipulation before a roll | Oracle valuation + `|spot − oracle|` guard on rolls and deposits |
| Curator steals funds | No such function; curators only write ranges; fees paid in shares |
| Hostile curators / dead oracle trap depositors | Withdraw is in kind, pro-rata, reads no price, never pausable (**invariant**) |
| Wash trading | Attacker pays full fees, earns ≤ perfFee of its slice's share (test: spent ~10× what it earned) |
| Sybils | 8 slots, optional bond, minimum-weight start, floor/cap |
| First-depositor inflation | Virtual shares (1e3) + min first deposit; NAV ignores loose ERC-20 |
| Reentrancy / callback abuse | Transient `nonReentrant`, CEI, `onlyPoolManager`, single pool |

Invariant suite (random deposits, withdrawals, swaps, proposals, oracle moves, rolls): depositors can always exit;
weights and allocations sum to 1; curators never receive tokens; hook accounting reconciles with PoolManager positions;
NAV equals an independent recomputation; rolls never fail under arbitraged flow.

## Deployments

| | Address |
|---|---|
| Chain | Unichain Sepolia (1301) — Uniswap addresses from the [official feed](https://developers.uniswap.org/deployments.json), verified on-chain: [`deployments/1301.json`](deployments/1301.json) |
| NoRegret | **Pending** — see [`deployments/1301.noregret.json`](deployments) once broadcast. The full deployment has been simulated on a fork of Unichain Sepolia (22.8M gas). |

Testnet uses `MockOracle` with an admin price pusher (the keeper bot) because there is no maintained price feed for our
test tokens; production would use [`ChainlinkOracleAdapter`](src/oracle/ChainlinkOracleAdapter.sol) (tested).

## Run it

```bash
forge test                                   # unit + fuzz + invariant + attacks + simulation
forge test --match-contract SimulationTest && node sim/plot.mjs   # backtest -> sim/out + sim/charts
forge snapshot                               # gas (.gas-snapshot)

# deploy (needs ~0.01 ETH on Unichain Sepolia in .env PRIVATE_KEY, plus AGENT_*_KEY entries)
forge script script/01_DeployNoRegret.s.sol --rpc-url unichain_sepolia --broadcast
node scripts/export-abis.mjs

cd agents && pnpm install && pnpm all        # keeper/market + curator agents (+ Claude agent if ANTHROPIC_API_KEY)
cd web && pnpm install && pnpm dev           # dApp on http://localhost:3000
```

## Prior art and what is new

Single-manager LP vaults (Arrakis, Gamma, Steer, Bunni; hackathon projects such as LPDAO, Silicon Vision Fund,
CuratedLP), LP tournaments with prizes (PoolArena), trader leaderboards (DexProfitWars). **NoRegret adds:**
same-pool salted competition (a fair, controlled comparison) + scoring against holding at the oracle price
(manipulation-resistant) + a reallocation rule with a stated regret guarantee + curators with zero custody.

## Limitations and roadmap

- **Paper curators:** score zero-capital curators counterfactually with `getFeeGrowthInside` on their proposed range
  (needs initialised ticks via dust positions, and paper ranges inside real ones so real liquidity dilutes
  thin-range manipulation). Not built.
- **Change-only rebalancing:** today every roll removes and re-adds every slice; adjusting only the delta saves gas.
- **Inventory:** rebalancing swaps are bounded by `maxRollDeviationTicks/2`; with thin external depth some inventory
  stays idle. Intents/UniswapX-style rebalancing is a natural next step.
- **Oracle:** Chainlink (or TWAP + Chainlink) on mainnet; the mock pusher is testnet-only.
- **More curators:** 8 slots today (bounded loops); batched rolls would lift this.
- Native ETH and fee-on-transfer tokens are not supported. No external audit.

## Docs

[ARCHITECTURE](docs/ARCHITECTURE.md) · [MATH](docs/MATH.md) · [THREAT_MODEL](docs/THREAT_MODEL.md) · [DEMO_SCRIPT](docs/DEMO_SCRIPT.md)

## Team

Avish Rakshe ([@avishrakshe](https://github.com/avishrakshe))
