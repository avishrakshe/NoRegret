// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Test} from "forge-std/Test.sol";

contract SleeveMathTest is Test {
    uint160 constant P1 = 79228162514264337593543950336; // sqrtPriceX96 for price 1.0

    function test_amounts_inRange_symmetricAtPriceOne() public pure {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(P1, -600, 600, 1e18);
        assertApproxEqAbs(a0, a1, 2, "symmetric range at P=1 holds equal amounts");
        assertGt(a0, 0);
    }

    function test_amounts_belowRange_allToken0() public pure {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(TickMath.getSqrtPriceAtTick(-1000), -600, 600, 1e18);
        assertGt(a0, 0);
        assertEq(a1, 0);
    }

    function test_amounts_aboveRange_allToken1() public pure {
        (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(TickMath.getSqrtPriceAtTick(1000), -600, 600, 1e18);
        assertEq(a0, 0);
        assertGt(a1, 0);
    }

    function test_value_atPriceOne() public pure {
        assertEq(SleeveMath.value(5e18, 3e18, P1), 8e18);
    }

    function test_value_atPriceFour() public pure {
        // sqrtP = 2 * 2^96 -> P = 4
        assertEq(SleeveMath.value(1e18, 0, uint160(2 * 2 ** 96)), 4e18);
        assertEq(SleeveMath.toToken0(4e18, uint160(2 * 2 ** 96)), 1e18);
    }

    function test_score_noMove_noFees_isZero() public pure {
        SleeveMath.ScoreInput memory s = _input(-600, 600, P1, P1, 0, 0);
        SleeveMath.ScoreOutput memory o = SleeveMath.score(s);
        assertEq(o.scoreWad, 0);
        assertEq(o.vEnd, o.vHodl);
    }

    function test_score_priceMove_noFees_isNegative_impermanentLoss() public pure {
        SleeveMath.ScoreInput memory s = _input(-6000, 6000, P1, TickMath.getSqrtPriceAtTick(2000), 0, 0);
        SleeveMath.ScoreOutput memory o = SleeveMath.score(s);
        assertLt(o.scoreWad, 0, "LP underperforms hodl without fees");
    }

    function test_score_feesCanBeatHodl() public pure {
        SleeveMath.ScoreInput memory s = _input(-6000, 6000, P1, TickMath.getSqrtPriceAtTick(200), 1e17, 1e17);
        SleeveMath.ScoreOutput memory o = SleeveMath.score(s);
        assertGt(o.scoreWad, 0);
    }

    function test_score_narrowerRange_moreIL() public pure {
        uint160 end = TickMath.getSqrtPriceAtTick(1500);
        SleeveMath.ScoreOutput memory wide = SleeveMath.score(_input(-60000, 60000, P1, end, 0, 0));
        SleeveMath.ScoreOutput memory narrow = SleeveMath.score(_input(-3000, 3000, P1, end, 0, 0));
        assertLt(narrow.scoreWad, wide.scoreWad, "concentration amplifies IL per unit capital");
    }

    function test_score_zeroStartValue_isZero() public pure {
        SleeveMath.ScoreInput memory s;
        s.sqrtPriceStart = P1;
        s.sqrtPriceEnd = P1;
        s.tickLower = -60;
        s.tickUpper = 60;
        assertEq(SleeveMath.score(s).scoreWad, 0);
    }

    function _input(int24 lo, int24 hi, uint160 pStart, uint160 pEnd, uint256 f0, uint256 f1)
        internal
        pure
        returns (SleeveMath.ScoreInput memory s)
    {
        uint128 liq = 1e21;
        (uint256 s0, uint256 s1) = SleeveMath.amountsForLiquidity(pStart, lo, hi, liq);
        s = SleeveMath.ScoreInput(pStart, pEnd, lo, hi, liq, s0, s1, f0, f1);
    }
}
