// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {Test} from "forge-std/Test.sol";

contract SleeveMathFuzzTest is Test {
    function _range(int24 a, int24 b) internal pure returns (int24 lo, int24 hi) {
        a = int24(bound(a, -200_000, 199_990));
        b = int24(bound(b, -200_000, 200_000));
        lo = a < b ? a : b;
        hi = a < b ? b : a;
        if (hi == lo) hi = lo + 10;
    }

    /// value() matches a straightforward reference (P = sqrtP^2 / 2^192 computed in one 512-bit mulDiv).
    function testFuzz_value_matchesReference(uint128 a0, uint128 a1, int24 tick) public pure {
        tick = int24(bound(tick, -400_000, 400_000));
        uint160 sp = TickMath.getSqrtPriceAtTick(tick);
        uint256 ref = FullMath.mulDiv(a0, uint256(sp) * uint256(sp) / (1 << 64), 1 << 128) + a1;
        uint256 got = SleeveMath.value(a0, a1, sp);
        // Two floor()s: the first loses < 1 wei which the second scales by sqrtP, so |err| <= 2 + sqrtP/2^96;
        // the reference itself truncates 64 bits of P, a relative error < 1e-9.
        assertApproxEqAbs(got, ref, 2 + uint256(sp) / 2 ** 96 + ref / 1e9, "value vs reference");
    }

    /// amountsForLiquidity round-trips through periphery LiquidityAmounts (liquidity never inflates).
    function testFuzz_amounts_roundTrip(int24 a, int24 b, int24 t, uint128 liq) public pure {
        (int24 lo, int24 hi) = _range(a, b);
        liq = uint128(bound(liq, 1e6, 1e30));
        t = int24(bound(t, -250_000, 250_000));
        uint160 sp = TickMath.getSqrtPriceAtTick(t);
        (uint256 x, uint256 y) = SleeveMath.amountsForLiquidity(sp, lo, hi, liq);
        uint128 back = LiquidityAmounts.getLiquidityForAmounts(
            sp, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), x, y
        );
        assertLe(back, liq, "rounding never creates liquidity");
    }

    /// Without fees a concentrated position never beats holding (impermanent loss >= 0), up to rounding.
    function testFuzz_score_noFees_neverBeatsHodl(int24 a, int24 b, int24 t0, int24 t1, uint128 liq) public pure {
        (int24 lo, int24 hi) = _range(a, b);
        liq = uint128(bound(liq, 1e12, 1e30));
        uint160 p0 = TickMath.getSqrtPriceAtTick(int24(bound(t0, -250_000, 250_000)));
        uint160 p1 = TickMath.getSqrtPriceAtTick(int24(bound(t1, -250_000, 250_000)));
        (uint256 s0, uint256 s1) = SleeveMath.amountsForLiquidity(p0, lo, hi, liq);
        SleeveMath.ScoreOutput memory o = SleeveMath.score(SleeveMath.ScoreInput(p0, p1, lo, hi, liq, s0, s1, 0, 0));
        // vEnd is computed from L directly, vHodl from rounded-down start amounts: allow a tiny tolerance.
        assertLe(o.excess, int256(o.vHodl / 1e12 + 4), "LP <= hodl without fees");
    }

    /// Adding fees increases the score monotonically.
    function testFuzz_score_feesMonotone(uint96 f0, uint96 f1, int24 t1) public pure {
        uint160 p0 = TickMath.getSqrtPriceAtTick(0);
        uint160 p1 = TickMath.getSqrtPriceAtTick(int24(bound(t1, -5000, 5000)));
        (uint256 s0, uint256 s1) = SleeveMath.amountsForLiquidity(p0, -6000, 6000, 1e22);
        SleeveMath.ScoreOutput memory a =
            SleeveMath.score(SleeveMath.ScoreInput(p0, p1, -6000, 6000, 1e22, s0, s1, 0, 0));
        SleeveMath.ScoreOutput memory b =
            SleeveMath.score(SleeveMath.ScoreInput(p0, p1, -6000, 6000, 1e22, s0, s1, f0, f1));
        assertGe(b.scoreWad, a.scoreWad);
    }
}
