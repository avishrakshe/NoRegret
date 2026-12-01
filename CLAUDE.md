# NoRegret — working notes for coding agents

UHI11 Hookathon (theme: Curated Liquidity). Deadline **3 Dec 2026**. Repo: github.com/avishrakshe/NoRegret (`main`).
Tagline: *The pool that learns who should manage it.*

## Environment rules (Windows, C: is full)
- Everything lives on **D:**. Dot-source `D:\tools\env.ps1` in every PowerShell call (sets TEMP/TMP=D:\tmp, FOUNDRY_DIR, npm/pnpm caches, PATH).
- Foundry binaries: `D:\tools\foundry\bin` (`C:\Users\HP\.foundry` is a junction to it). solc downloads: `C:\Users\HP\.svm` → junction to `D:\cache\home.svm`.
- `anvil.exe` is blocked by Windows Application Control (Smart App Control). Not needed: tests use forge's in-process EVM; deploys use `forge script --broadcast`.
- No Git Bash on this machine; use PowerShell. pnpm store: `D:\cache\pnpm-store`.
- Never commit `.env` (holds the generated deployer key). Scan `git diff --cached` before committing.

## Product spec (condensed)
One v4 pool, one hook = vault. Up to 8 curators (slot 0 = passive full-range benchmark, owned by nobody).
Each curator manages a **slice**: a real v4 position owned by the hook with `salt = bytes32(curatorId)`, so all
curators face identical order flow. Curators can only `proposeRange(id, lower, upper, feeVote)`; they never touch funds.

Per epoch, per slice, all valued at the **oracle** price (never spot):
`score = (V_end + fees − V_hodl) / V_start` where start amounts = amountsForLiquidity(P_start, range, L),
V_hodl = start amounts at P_end, V_end = amountsForLiquidity(P_end, range, L) at P_end.

Hedge: `w_i ← w_i · exp(η · clip(score_i))`, normalise, min weight (fixed-share style), then allocation with
floor (trial slice) and cap. Regret O(c·√(T ln N)); floor/cap/price impact loosen it (documented in docs/MATH.md).

Curated fee: capital-weighted median of curator fee votes, clamped, cached at roll; `beforeSwap` returns
`cachedFee | OVERRIDE_FEE_FLAG`. Performance fee: `perfFeeBps` of positive excess vs hodl, per-curator HWM on an
excess-return index, paid as minted shares. Keeper reward: bps of collected fees, paid in-kind to `rollEpoch` caller.

## Key design decisions (verified in lib/uniswap-hooks/lib/v4-core/src)
- `Hooks.beforeInitialize` is `noSelfCall` → hook's `beforeInitialize` ALWAYS reverts; only `initializePool`
  (hook calls `poolManager.initialize` itself) can create a pool with this hook. Pool must use DYNAMIC_FEE_FLAG.
- Hook's own `modifyLiquidity`/`swap` skip its callbacks (Hooks.sol `msg.sender == address(self)`).
- `modifyLiquidity` returns `(callerDelta = principal + fees, feesAccrued)`; removing liquidity collects all fees.
- Idle buffer = hook's ERC-6909 claims (`poolManager.balanceOf(hook, currency.toId())`). Deposits are pulled into
  the hook then settled + minted as claims inside `unlock`. Roll/withdraw settle **net** deltas only.
- Withdraw: in-kind, pro-rata, no oracle read, never pausable. Slices' epoch snapshots are scaled down by the same
  fraction so scores stay consistent. Fees collected mid-epoch are tracked per slice for scoring.
- Rebalance at roll: remove all slices → score → Hedge → perf fee → re-add at target capital (L sized at spot,
  uniformly scaled down to available inventory). Leftover stays idle (no swaps; documented limitation).
- Shares: hook is the ERC-20 (`nrLP`, solady). Virtual shares/assets offset + min first deposit.
- Owner powers are minimal: one-time `initializePool`, pause *deposits* only. No oracle/param changes post-deploy.

## Layout
src/NoRegretHook.sol, src/libraries/{SleeveMath,Hedge,CuratedFee}.sol, src/oracle/{MockOracle,ChainlinkOracleAdapter}.sol,
test/{unit,fuzz,invariant,attacks}/, test/Simulation.t.sol → sim/out/*.csv → sim/plot → sim/charts/,
script/00..04, deployments/<chainId>.json, agents/ (TS+viem), web/ (Next.js), docs/.

## Engineering rules
Conventional commits, push after each green milestone, never force-push. `forge build && forge test` before commit.
Never invent addresses/numbers/tx hashes. Custom errors, NatSpec, CEI, onlyPoolManager, nonReentrant, bounded loops.

## Status (2026-12-01)
- Done: contracts (hook 23.3 KB + SliceLib/Hedge/CuratedFee/SleeveMath), 101 tests (unit/fuzz/invariant/attacks/sim), src coverage 98.8% lines, CI green,
  backtest + charts, deploy script (fork-simulated OK), agents, web dApp, docs.
- Builds use legacy codegen (fast, ~15 s). via_ir is NOT needed; keep it off. Hook owner is a constructor arg (CREATE2 factory is msg.sender).
- Deployed on Unichain Sepolia (hook 0xCf5fddD2A0d2AEd90fc7DB38c55FB0c5aB38A080), epochs 2–4 rolled live.
- Web live: https://noregret-lovat.vercel.app — Vercel project `noregret`, Root Directory `web`, auto-deploys on push to
  `main`. Deploy via git push (don't `vercel deploy` from repo root: it would upload the root `.env`).

## Blocked on Avish
- Fund the generated deployer **0x58463B3d4E49AF6909c6F8f53b4B0fbEb9733f37** with Unichain Sepolia ETH
  (faucet, or bridge Sepolia ETH). Key is in local `.env` only.
- Optional: explorer API key for verification; `ANTHROPIC_API_KEY` for the LLM agent; Vercel login for web deploy.
- Record the 3-minute video and submit the form.
