// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FixedPoint128} from "@uniswap/v4-core/src/libraries/FixedPoint128.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

import {INoRegretHook} from "../interfaces/INoRegretHook.sol";
import {SleeveMath} from "./SleeveMath.sol";

/// @title SliceLib
/// @notice Position operations on one curator slice, executed in the hook's context.
/// @dev An EXTERNAL library: the hook `delegatecall`s it, so `address(this)` is the hook, the PoolManager sees the
///      hook as `msg.sender` (and therefore as position owner), `Curator storage` points into the hook's storage and
///      events are logged by the hook. Split out only to keep the hook under the EIP-170 size limit.
///      Every position is keyed by `salt = bytes32(curatorId)`.
library SliceLib {
    using FixedPointMathLib for uint256;
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 internal constant WAD = 1e18;
    uint128 internal constant UNIT_LIQUIDITY = 1e18;

    /// @notice Result of harvesting (removing and scoring) one slice at a roll.
    struct Harvest {
        uint256 amount0; // tokens returned by the removal (principal + fees)
        uint256 amount1;
        uint256 fees0; // fees collected by the removal
        uint256 fees1;
        int256 score; // (V_end + fees - V_hodl) / V_start, WAD
        int256 excess; // V_end + fees - V_hodl, token1 units
        uint256 vStart;
        uint256 vFees;
        uint256 perfValue; // performance fee owed to the curator, token1 units
    }

    /// @notice Removes ALL liquidity of slice `i`, scores it against holding at the oracle price and updates the
    ///         curator's excess-return index / high-water mark.
    /// @param startP Oracle sqrtPrice at the start of the epoch.
    /// @param endP Oracle sqrtPrice now.
    function harvest(
        IPoolManager pm,
        PoolKey storage key,
        INoRegretHook.Curator storage c,
        uint256 i,
        uint160 startP,
        uint160 endP,
        uint256 perfFeeBps
    ) public returns (Harvest memory h) {
        uint128 liq = c.liquidity;
        (BalanceDelta delta, BalanceDelta fees) = pm.modifyLiquidity(
            key, ModifyLiquidityParams(c.tickLower, c.tickUpper, -int256(uint256(liq)), bytes32(i)), ""
        );
        h.amount0 = uint256(int256(delta.amount0()));
        h.amount1 = uint256(int256(delta.amount1()));
        h.fees0 = uint256(int256(fees.amount0()));
        h.fees1 = uint256(int256(fees.amount1()));

        SleeveMath.ScoreOutput memory o = SleeveMath.score(
            SleeveMath.ScoreInput({
                sqrtPriceStart: startP,
                sqrtPriceEnd: endP,
                tickLower: c.tickLower,
                tickUpper: c.tickUpper,
                liquidity: liq,
                start0: c.start0,
                start1: c.start1,
                fees0: c.fees0 + h.fees0,
                fees1: c.fees1 + h.fees1
            })
        );
        h.score = o.scoreWad;
        h.excess = o.excess;
        h.vStart = o.vStart;
        h.vFees = o.vFees;
        c.lastScore = o.scoreWad;
        c.liquidity = 0;
        c.fees0 = 0;
        c.fees1 = 0;

        // Excess-return index: idx *= (1 + score). Fees only on the part above the high-water mark.
        uint256 idx = c.excessIndex;
        int256 grown = int256(idx) + (int256(idx) * o.scoreWad) / int256(WAD);
        uint256 newIdx = grown > 0 ? uint256(grown) : 1;
        uint256 hwm = c.highWaterMark;
        if (newIdx > hwm) {
            if (c.owner != address(0) && perfFeeBps != 0) {
                uint256 base = idx > hwm ? idx : hwm;
                h.perfValue = o.vStart.mulDiv(newIdx - base, idx) * perfFeeBps / 10_000;
            }
            c.highWaterMark = newIdx;
        }
        c.excessIndex = newIdx;
    }

    /// @notice Removes `shares/denom` of slice `i`'s liquidity for a withdrawal.
    /// @return r [out0, out1, kept0, kept1]: amounts owed to the withdrawer (principal + pro-rata share of the fees
    ///         collected now) and fees that stay with the remaining holders (become idle claims)
    function withdraw(
        IPoolManager pm,
        PoolKey storage key,
        INoRegretHook.Curator storage c,
        uint256 i,
        uint256 shares,
        uint256 denom
    ) public returns (uint256[4] memory r) {
        uint128 liq = c.liquidity;
        if (liq == 0) return r;
        uint128 dL = uint128(uint256(liq).mulDiv(shares, denom)); // rounds down: vault-favourable
        if (dL == 0) return r;
        uint256 f0;
        uint256 f1;
        (r[0], r[1], f0, f1) = _remove(pm, key, c, i, dL);
        r[2] = f0 - f0.mulDiv(shares, denom);
        r[3] = f1 - f1.mulDiv(shares, denom);
        r[0] += f0 - r[2];
        r[1] += f1 - r[3];
        _rescale(c, liq, liq - dL, f0, f1);
    }

    /// @dev Removes `dL` from slice `i`; returns principal and collected fees separately.
    function _remove(IPoolManager pm, PoolKey storage key, INoRegretHook.Curator storage c, uint256 i, uint128 dL)
        private
        returns (uint256 p0, uint256 p1, uint256 f0, uint256 f1)
    {
        (BalanceDelta delta, BalanceDelta fees) = pm.modifyLiquidity(
            key, ModifyLiquidityParams(c.tickLower, c.tickUpper, -int256(uint256(dL)), bytes32(i)), ""
        );
        f0 = uint256(int256(fees.amount0()));
        f1 = uint256(int256(fees.amount1()));
        p0 = uint256(int256(delta.amount0())) - f0;
        p1 = uint256(int256(delta.amount1())) - f1;
    }

    /// @dev Keeps this epoch's score consistent after a partial removal: the slice's start snapshot and retained
    ///      fees are scaled by the surviving fraction of liquidity.
    function _rescale(INoRegretHook.Curator storage c, uint128 liq, uint128 remaining, uint256 f0, uint256 f1) private {
        c.start0 = c.start0.mulDiv(remaining, liq);
        c.start1 = c.start1.mulDiv(remaining, liq);
        c.fees0 = (c.fees0 + f0).mulDiv(remaining, liq);
        c.fees1 = (c.fees1 + f1).mulDiv(remaining, liq);
        c.liquidity = remaining;
    }

    /// @notice Inputs for {deploy}.
    struct DeployArgs {
        uint256 n; // curator slots
        uint256 nav; // vault value to deploy, token1 units at the oracle price
        uint160 sqrtSpot; // pool price (where adds are priced)
        uint160 sqrtOracle; // oracle price (valuation + snapshots)
        uint256 avail0; // liquid inventory
        uint256 avail1;
        uint256 nextEpoch;
        int24 maxSwapTicks; // price-impact bound of the inventory rebalance swap (0 disables it)
        bool[] active;
        uint256[] alloc; // WAD capital fractions
    }

    /// @notice Re-adds every active slice with `alloc_i · nav` of capital at its curator's latest range.
    /// @dev 1) Plan liquidity per slice at spot. 2) If the inventory ratio does not match what the ranges need,
    ///      swap the excess token against the REST of the pool (our slices are out at this point) up to a hard
    ///      price limit of `maxSwapTicks`. The hook's own swaps skip its `beforeSwap`, so they pay the pool's base
    ///      LP fee (0 for this dynamic-fee pool): the only cost is bounded price impact. 3) Re-plan at the new spot,
    ///      scale uniformly to the inventory, add. Whatever cannot be placed stays idle as ERC-6909 claims.
    /// @return avail0 inventory left after the adds (becomes idle)
    /// @return avail1 idem
    function deploy(IPoolManager pm, PoolKey storage key, INoRegretHook.Curator[8] storage cs, DeployArgs memory a)
        public
        returns (uint256 avail0, uint256 avail1)
    {
        uint256[] memory liq = new uint256[](a.n);
        uint256[2] memory need = _planAll(cs, a, liq);
        if (a.maxSwapTicks > 0 && _rebalance(pm, key, a, need)) need = _planAll(cs, a, liq);
        uint256 scale = FixedPointMathLib.min(_fit(a.avail0, need[0], a.n), _fit(a.avail1, need[1], a.n));
        scale = scale.mulDiv(WAD - 1e9, WAD); // 1e-9 haircut: add-liquidity round-ups can never overdraw
        for (uint256 i; i < a.n; ++i) {
            uint256 L = liq[i].mulDiv(scale, WAD);
            if (L != 0) _add(pm, key, cs[i], i, uint128(L), a);
        }
        return (a.avail0, a.avail1);
    }

    function _planAll(INoRegretHook.Curator[8] storage cs, DeployArgs memory a, uint256[] memory liq)
        private
        returns (uint256[2] memory need)
    {
        for (uint256 i; i < a.n; ++i) {
            liq[i] = 0;
            if (!a.active[i] || a.alloc[i] == 0) continue;
            INoRegretHook.Curator storage c = cs[i];
            if (c.nextTickLower != c.nextTickUpper) {
                (c.tickLower, c.tickUpper) = (c.nextTickLower, c.nextTickUpper);
                (c.nextTickLower, c.nextTickUpper) = (0, 0);
            }
            (uint256 u0, uint256 u1) =
                SleeveMath.amountsForLiquidity(a.sqrtSpot, c.tickLower, c.tickUpper, UNIT_LIQUIDITY);
            uint256 unitValue = SleeveMath.value(u0, u1, a.sqrtOracle);
            if (unitValue == 0) continue;
            uint256 L = a.nav.mulDiv(a.alloc[i], WAD).mulDiv(UNIT_LIQUIDITY, unitValue);
            liq[i] = L;
            need[0] += u0.mulDivUp(L, UNIT_LIQUIDITY);
            need[1] += u1.mulDivUp(L, UNIT_LIQUIDITY);
        }
    }

    /// @dev Swaps inventory toward the token ratio the planned ranges need, bounded by `maxSwapTicks`.
    function _rebalance(IPoolManager pm, PoolKey storage key, DeployArgs memory a, uint256[2] memory need)
        private
        returns (bool)
    {
        PoolKey memory k = key;
        if (pm.getLiquidity(k.toId()) == 0) return false; // nothing to trade against
        (bool zeroForOne, uint256 amountIn) = _rebalanceAmount(a, need);
        if (amountIn == 0) return false;
        int24 spotTick = TickMath.getTickAtSqrtPrice(a.sqrtSpot);
        uint160 limit = TickMath.getSqrtPriceAtTick(zeroForOne ? spotTick - a.maxSwapTicks : spotTick + a.maxSwapTicks);
        BalanceDelta d = pm.swap(k, SwapParams(zeroForOne, -int256(amountIn), limit), "");
        a.avail0 = uint256(int256(a.avail0) + d.amount0());
        a.avail1 = uint256(int256(a.avail1) + d.amount1());
        (a.sqrtSpot,,,) = pm.getSlot0(k.toId());
        return true;
    }

    /// @dev Value gap between the inventory's token0 share and the share the planned ranges need.
    function _rebalanceAmount(DeployArgs memory a, uint256[2] memory need)
        private
        pure
        returns (bool zeroForOne, uint256 amountIn)
    {
        uint256 v0 = SleeveMath.value(a.avail0, 0, a.sqrtOracle);
        uint256 total = v0 + a.avail1;
        uint256 needV0 = SleeveMath.value(need[0], 0, a.sqrtOracle);
        if (total == 0 || needV0 + need[1] == 0) return (false, 0);
        uint256 target0 = total.mulDiv(needV0, needV0 + need[1]);
        zeroForOne = v0 > target0; // too much token0 -> sell token0
        uint256 gap = zeroForOne ? v0 - target0 : target0 - v0;
        if (gap * 1000 < total) return (false, 0); // < 0.1%: not worth moving the price
        amountIn = zeroForOne ? SleeveMath.toToken0(gap, a.sqrtOracle) : gap;
    }

    /// @dev Largest WAD scale such that `need · scale` fits in `avail` minus a few wei of round-up margin.
    function _fit(uint256 avail, uint256 need, uint256 n) private pure returns (uint256) {
        if (need == 0) return WAD;
        uint256 margin = 2 * n + 2;
        return FixedPointMathLib.min(WAD, (avail > margin ? avail - margin : 0).mulDiv(WAD, need));
    }

    /// @dev Adds `L` to slice `i` and snapshots its start amounts at the ORACLE price.
    function _add(
        IPoolManager pm,
        PoolKey storage key,
        INoRegretHook.Curator storage c,
        uint256 i,
        uint128 L,
        DeployArgs memory a
    ) private {
        (BalanceDelta delta,) = pm.modifyLiquidity(
            key, ModifyLiquidityParams(c.tickLower, c.tickUpper, int256(uint256(L)), bytes32(i)), ""
        );
        a.avail0 -= uint256(-int256(delta.amount0()));
        a.avail1 -= uint256(-int256(delta.amount1()));
        c.liquidity = L;
        _snapshot(c, a.sqrtOracle, a.nextEpoch, i);
    }

    function _snapshot(INoRegretHook.Curator storage c, uint160 p, uint256 nextEpoch, uint256 i) private {
        (uint256 s0, uint256 s1) = SleeveMath.amountsForLiquidity(p, c.tickLower, c.tickUpper, c.liquidity);
        c.start0 = s0;
        c.start1 = s1;
        uint256 v = SleeveMath.value(s0, s1, p);
        emit INoRegretHook.SliceDeployed(nextEpoch, i, c.tickLower, c.tickUpper, c.liquidity, v);
    }

    /// @notice Value of slice `i` (position amounts + uncollected fees) in token1 units at price `p`.
    function value(IPoolManager pm, PoolId id, INoRegretHook.Curator storage c, uint256 i, uint160 p)
        public
        view
        returns (uint256)
    {
        if (c.liquidity == 0) return 0;
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(p, c.tickLower, c.tickUpper, c.liquidity);
        (uint256 f0, uint256 f1) = uncollectedFees(pm, id, c, i);
        return SleeveMath.value(a0 + f0, a1 + f1, p);
    }

    /// @notice Token amounts that `shares/denom` of slice `i` would return at spot price `spot`.
    function preview(
        IPoolManager pm,
        PoolId id,
        INoRegretHook.Curator storage c,
        uint256 i,
        uint160 spot,
        uint256 shares,
        uint256 denom
    ) public view returns (uint256 a0, uint256 a1) {
        if (c.liquidity == 0) return (0, 0);
        uint128 dL = uint128(uint256(c.liquidity).mulDiv(shares, denom));
        (a0, a1) = SleeveMath.amountsForLiquidity(spot, c.tickLower, c.tickUpper, dL);
        (uint256 f0, uint256 f1) = uncollectedFees(pm, id, c, i);
        a0 += f0.mulDiv(shares, denom);
        a1 += f1.mulDiv(shares, denom);
    }

    /// @notice Fees accrued to slice `i` in the pool and not yet collected (exact v4 fee-growth maths).
    function uncollectedFees(IPoolManager pm, PoolId id, INoRegretHook.Curator storage c, uint256 i)
        public
        view
        returns (uint256 f0, uint256 f1)
    {
        (uint128 liq, uint256 last0, uint256 last1) =
            pm.getPositionInfo(id, address(this), c.tickLower, c.tickUpper, bytes32(i));
        if (liq == 0) return (0, 0);
        (uint256 in0, uint256 in1) = pm.getFeeGrowthInside(id, c.tickLower, c.tickUpper);
        unchecked {
            f0 = FullMath.mulDiv(in0 - last0, liq, FixedPoint128.Q128);
            f1 = FullMath.mulDiv(in1 - last1, liq, FixedPoint128.Q128);
        }
    }

    /// @notice Tick of a sqrtPriceX96 (kept here so the hook does not inline TickMath).
    function tickAt(uint160 sqrtPriceX96) public pure returns (int24) {
        return TickMath.getTickAtSqrtPrice(sqrtPriceX96);
    }
}
