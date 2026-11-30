// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FixedPoint128} from "@uniswap/v4-core/src/libraries/FixedPoint128.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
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

    /// @notice Applies a pending range proposal and sizes the liquidity worth `target` (token1 units at the
    ///         oracle price) for the range at the current SPOT price, where the PoolManager will price the add.
    /// @return r [L, need0, need1]: liquidity before inventory scaling and the tokens it requires (rounded up)
    function plan(INoRegretHook.Curator storage c, uint160 spot, uint160 oracleP, uint256 target)
        public
        returns (uint256[3] memory r)
    {
        if (c.nextTickLower != c.nextTickUpper) {
            (c.tickLower, c.tickUpper) = (c.nextTickLower, c.nextTickUpper);
            (c.nextTickLower, c.nextTickUpper) = (0, 0);
        }
        (uint256 u0, uint256 u1) = SleeveMath.amountsForLiquidity(spot, c.tickLower, c.tickUpper, UNIT_LIQUIDITY);
        uint256 unitValue = SleeveMath.value(u0, u1, oracleP);
        if (unitValue == 0) return r;
        r[0] = target.mulDiv(UNIT_LIQUIDITY, unitValue);
        r[1] = u0.mulDivUp(r[0], UNIT_LIQUIDITY);
        r[2] = u1.mulDivUp(r[0], UNIT_LIQUIDITY);
    }

    /// @notice Adds `L` liquidity to slice `i` and snapshots its start amounts at the ORACLE price.
    /// @return spent0 token0 paid into the pool
    /// @return spent1 token1 paid into the pool
    function add(
        IPoolManager pm,
        PoolKey storage key,
        INoRegretHook.Curator storage c,
        uint256 i,
        uint128 L,
        uint160 oracleP,
        uint256 nextEpoch
    ) public returns (uint256 spent0, uint256 spent1) {
        int24 lo = c.tickLower;
        int24 hi = c.tickUpper;
        (BalanceDelta delta,) =
            pm.modifyLiquidity(key, ModifyLiquidityParams(lo, hi, int256(uint256(L)), bytes32(i)), "");
        spent0 = uint256(-int256(delta.amount0()));
        spent1 = uint256(-int256(delta.amount1()));
        c.liquidity = L;
        _snapshot(c, oracleP, nextEpoch, i);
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
