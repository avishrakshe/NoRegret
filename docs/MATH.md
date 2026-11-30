# NoRegret — the maths

## 1. Scoring a slice against holding

Each curator *i* runs one slice: liquidity `L` in `[a, b)` (ticks), a real v4 position owned by the hook with
`salt = i`. At the start of an epoch the hook records the oracle price `P₀` and the slice's token amounts at that
price, `(x₀, y₀) = amounts(L, a, b, P₀)`. At the roll, with oracle price `P₁` and fees `(f₀, f₁)` collected by the
position (exactly, from `modifyLiquidity`'s `feesAccrued`):

```
V_start = x₀·P₀ + y₀                 (start tokens at the start price)
V_hodl  = x₀·P₁ + y₀                 (start tokens, simply held, at the end price)
V_end   = x₁·P₁ + y₁,  (x₁, y₁) = amounts(L, a, b, P₁)
V_fees  = f₀·P₁ + f₁

score_i = (V_end + V_fees − V_hodl) / V_start
```

All values are in token1 units, computed in `SleeveMath` with v4-core's `SqrtPriceMath` (the pool's own maths), all
rounding down. Properties (tested in `test/fuzz/SleeveMath.fuzz.t.sol`):

- **Without fees a range never beats holding** (`V_end ≤ V_hodl`): LP value is concave in price. This is the
  impermanent-loss / LVR term, and narrower ranges amplify it per unit capital.
- **Fees enter additively**, so the score is exactly "fee income minus the cost of being an LP".
- **Spot is never used.** The amounts depend only on the range and the two oracle prices, so pushing the pool's spot
  price cannot move a score. Rolls also revert unless `|spotTick − oracleTick| ≤ maxRollDeviationTicks`.
- **Withdrawals mid-epoch** remove a fraction of the slice; the hook scales `x₀, y₀` and the retained fees by the
  surviving liquidity, so the score stays a per-unit-capital number (`test_withdraw_partialKeepsScoreConsistent`).

## 2. Hedge (exponential weights)

Weights live on the simplex over active curators. After each epoch with clipped scores `s_i = clip(score_i, −c, c)`:

```
w_i ← w_i · exp(η · s_i)
w   ← w / Σw
w_i ← max(w_i, w_min); renormalise          (fixed-share floor on WEIGHTS)
```

Then capital allocations are the closest "proportional" vector inside the box `[floor, cap]`:

```
alloc_i = clamp(λ · w_i, floor, cap)   with λ chosen so that Σ alloc_i = 1
```

`Σ clamp(λ·w_i)` is continuous and non-decreasing in λ, from `n·floor ≤ 1` to `n·cap ≥ 1`, so `Hedge.allocate`
finds λ by bisection — exact, and order-preserving (more weight never means less capital). A naive "pin violators and
renormalise" pass is wrong in mixed cases (e.g. weights (0.9, 0.05, 0.05), floor 0.2, cap 0.5 must give
(0.5, 0.25, 0.25)); that case is a unit test.

## 3. Regret guarantee

Treat curators as *experts* and clipped scores as rewards `r_i(t) ∈ [−c, c]`. Hedge with a fixed learning rate η
guarantees, for any sequence of rewards (Freund & Schapire 1997; Hoeffding's lemma on a range of width 2c):

```
Regret_T = max_i Σ_t r_i(t) − Σ_t Σ_i w_i(t)·r_i(t)  ≤  ln N / η  +  η · T · c² / 2
```

With `η* = √(2 ln N / (T c²))` this is `c · √(2 T ln N)` = **O(√(T ln N))**: the average regret per epoch vanishes,
i.e. the vault asymptotically does as well as the best curator *in hindsight*, without knowing in advance who that is.

The `w_min` floor makes it the **fixed-share** variant (Herbster & Warmuth 1998), which bounds regret against the best
*sequence* of experts with `k` switches by roughly `O(c·√(T·(k·ln N + k·ln(T/k))))`. This is what lets capital move
after a regime change instead of being stuck with the early winner — the behaviour the backtest shows.

### What loosens the bound (stated honestly)

1. **Floor and cap.** Capital follows `alloc`, not `w`. Where they differ (trial slices for newcomers, the cap on the
   leader), the vault's realised reward differs from the Hedge mixture by at most `c · Σ_i |alloc_i − w_i|` per epoch.
   The floor is the price of giving newcomers a trial; the cap is the price of not letting one curator dominate.
2. **Rewards are not exogenous.** A slice's fee income depends on its own size (it competes with other liquidity in
   its range) and redeployment has price impact. The guarantee is about the *realised* scores; counterfactual
   allocations would have produced slightly different scores.
3. **Clip and η are set for responsiveness, not for the worst case.** The backtest uses `c = 5%` and `η = 150`. Real
   per-epoch scores were ≈ ±0.1–3%, so the worst-case bound with these parameters (`ln4/150 + 150·64·0.05²/2`) is
   vacuous, and even with the optimal `η*` it is `0.05·√(2·64·ln4) ≈ 66%` over 64 epochs — far above anything observed.
   The **measured** regret against the best curator in hindsight was **0.62%** over 64 epochs
   (`sim/out/summary.json`). Tightening `c` to the realistic score range (e.g. 1%) gives a bound of ≈13% at `η*`.
4. **Oracle quality.** Scores are exactly as good as the oracle price (see THREAT_MODEL.md).

## 4. Curated fee

The pool's LP fee is the **capital-weighted median** of curators' fee votes, clamped to `[minFee, maxFee]`, recomputed
at each roll and returned from `beforeSwap` with `OVERRIDE_FEE_FLAG`. A median ignores outliers unless they control
half the capital, and the cap keeps any single curator below that. Fuzz-tested against a brute-force reference.

## 5. Performance fee with a high-water mark

Each curator has an excess-return index `I ← I · (1 + score)`. When `I` exceeds its high-water mark `H`, the curator is
owed `perfFeeBps × V_start × (I_new − max(I_old, H)) / I_old`, paid by minting shares worth that value
(`shares = v·S / (NAV − v)`), and `H ← I_new`. Losing epochs pay nothing, and a curator must first recover past losses
before earning again.

## 6. Shares

`shares = value · (S + 10³) / (NAV + 1)` (rounded down) with deposits valued at the oracle price; withdrawals remove
`⌊L_i · s / (S + 10³)⌋` from every slice plus the same fraction of idle claims. The virtual offset makes first-depositor
inflation uneconomic (`test_first_depositor_inflation`); rounding always favours the vault
(`testFuzz_depositWithdraw_neverProfits`).
