# NoRegret — Architecture

## System

```mermaid
flowchart LR
    subgraph Users
      D[Depositors]
      C1[Curator: human / multisig]
      C2[Curator: AI agent key]
      K[Keeper: anyone]
      T[Traders]
    end
    subgraph NoRegret["NoRegretHook (hook + ERC-20 vault nrLP)"]
      V[Vault: shares, NAV, idle ERC-6909 claims]
      R[Curator registry + mandate]
      E[Epoch engine: score → Hedge → redeploy]
      F[beforeSwap: curated fee override]
    end
    SL[SliceLib — external library, delegatecalled]
    O[(Oracle: MockOracle / ChainlinkOracleAdapter)]
    PM[(Uniswap v4 PoolManager)]
    D -- deposit / withdraw --> V
    C1 -- proposeRange only --> R
    C2 -- proposeRange only --> R
    K -- rollEpoch --> E
    T -- swap --> PM
    PM -- beforeSwap --> F
    E --> SL --> PM
    V --> PM
    E -. reads .-> O
    V -. reads .-> O
```

- **One pool, one hook.** `beforeInitialize` always reverts; v4 skips it only when the hook itself calls
  `initialize` (from `initializePool`), so no other pool can ever attach this hook.
- **Slices are salted positions.** Curator *i*'s slice is the hook's position `(hook, tickLower, tickUpper, salt=i)`.
- **Idle buffer = ERC-6909 claims** held by the hook in the PoolManager (`poolManager.mint/burn`).
- **SliceLib** holds the per-slice position logic. It is an *external* library, so the hook `delegatecall`s it: the
  PoolManager still sees the hook as `msg.sender` (position owner), storage pointers point into the hook, and events
  are emitted by the hook. Split out only to keep the hook under the 24,576-byte limit (hook: 23.3 KB).
- **Periphery:** `NoRegretRouter` (Permit2 batch-signature deposits), `NoRegretLens` (UI/agent reads).

## `rollEpoch()` — one unlock, net settlement

```mermaid
sequenceDiagram
    autonumber
    participant K as Keeper
    participant H as NoRegretHook
    participant L as SliceLib (delegatecall)
    participant PM as PoolManager
    participant O as Oracle
    K->>H: rollEpoch()
    H->>PM: unlock(ROLL)
    PM->>H: unlockCallback
    H->>O: latestSqrtPriceX96 (fresh?)
    H->>PM: getSlot0 — |spot − oracle| ≤ guard?
    loop every slice i
      H->>L: harvest(i)
      L->>PM: modifyLiquidity(−L, salt=i) → principal + feesAccrued
      L-->>H: score_i = (V_end + fees − V_hodl)/V_start @ oracle
    end
    H->>H: Hedge.update → Hedge.allocate (floor/cap) · retirements · keeper cut · NAV
    H->>H: mint performance-fee shares (high-water mark)
    H->>L: deploy(alloc)
    L->>L: plan L_i at spot for alloc_i · NAV
    L->>PM: swap(excess → needed token, price limit ±maxRoll/2)  [hook's own swap: no hook fee]
    L->>PM: modifyLiquidity(+L_i, salt=i) for each slice (scaled to inventory)
    H->>PM: mint/burn ERC-6909 claims for the NET idle change; take keeper reward
    H->>H: curated fee = weighted median(votes, alloc); epoch++
    PM-->>H: all deltas zero → unlock returns
```

Every token movement inside the roll is a flash-accounting delta; only the **net** change of the idle buffer and the
keeper's reward are settled at the end. If the books did not balance, `unlock` would revert (`CurrencyNotSettled`).

## Deposit and withdraw flows

```mermaid
sequenceDiagram
    participant U as Depositor
    participant H as NoRegretHook
    participant PM as PoolManager
    U->>H: deposit(a0, a1) (or NoRegretRouter.depositWithPermit2)
    H->>H: NAV @ oracle, spot-deviation guard, shares = value·(S+1e3)/(NAV+1)
    H->>PM: unlock(DEPOSIT): sync · transfer · settle · mint claims to hook
    H-->>U: nrLP shares
    U->>H: withdraw(shares)
    H->>H: burn shares first (CEI)
    H->>PM: unlock(WITHDRAW)
    loop every slice
      H->>PM: modifyLiquidity(−L_i·s/S, salt=i)
    end
    H->>PM: burn idle share of claims; mint kept fees; take tokens to user
    Note over H,PM: No oracle read anywhere in withdraw — it cannot be blocked by a stale oracle or by curators.
```

## Hook permissions

| Flag | Why |
|---|---|
| `beforeInitialize` | always reverts → only `initializePool` can create the (single) pool |
| `beforeSwap` | returns `curatedFee | OVERRIDE_FEE_FLAG` — one SLOAD per swap |
| everything else | off. The hook's own `modifyLiquidity`/`swap` skip its callbacks anyway (v4 `noSelfCall`) |

## Off-chain

- `agents/` (TypeScript + viem): `keeper.ts` (testnet market: oracle random walk, noise trades, arbitrage via Uniswap's
  `PoolSwapTest`, and `rollEpoch` when due), `momentum-agent.ts`, `mean-reversion-agent.ts`, `llm-agent.ts` (Claude
  picks a range through a validated JSON schema). Curator keys can only call `proposeRange`.
- `web/` (Next.js 16 + wagmi 3): reads state with multicalls and the Lens; history is rebuilt from `EpochRolled` /
  `CuratorScored` events via `getLogs` — no backend.
- `sim/`: `test/Simulation.t.sol` writes `sim/out/epochs.csv`; `sim/plot.mjs` produces `summary.json` and SVG charts.
