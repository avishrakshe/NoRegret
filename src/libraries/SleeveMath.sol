// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/// @title SleeveMath
/// @notice Pure valuation maths for one curator slice ("sleeve"): token amounts of a concentrated position,
///         value in token1 units at a given price, and the slice's score versus simply holding its start tokens.
/// @dev All values are denominated in raw token1 units. Prices are Uniswap sqrtPriceX96 (token1 per token0).
///      Every function rounds DOWN, which under-values the vault (conservative for share pricing).
library SleeveMath {
    /// @notice 1.0 in WAD fixed point.
    int256 internal constant WAD = 1e18;

    /// @notice Token amounts held by `liquidity` in `[tickLower, tickUpper)` at price `sqrtPriceX96`.
    /// @dev Mirrors Pool.modifyLiquidity's principal maths (SqrtPriceMath), rounding down.
    function amountsForLiquidity(uint160 sqrtPriceX96, int24 tickLower, int24 tickUpper, uint128 liquidity)
        internal
        pure
        returns (uint256 amount0, uint256 amount1)
    {
        if (liquidity == 0) return (0, 0);
        uint160 sqrtA = TickMath.getSqrtPriceAtTick(tickLower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(tickUpper);
        if (sqrtPriceX96 <= sqrtA) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtA, sqrtB, liquidity, false);
        } else if (sqrtPriceX96 < sqrtB) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtB, liquidity, false);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtA, sqrtPriceX96, liquidity, false);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtA, sqrtB, liquidity, false);
        }
    }

    /// @notice Value of `(amount0, amount1)` in token1 units at `sqrtPriceX96`: `amount1 + amount0 · P`.
    /// @dev P = sqrtP² / 2^192, applied as two 512-bit mulDivs to avoid overflow.
    function value(uint256 amount0, uint256 amount1, uint160 sqrtPriceX96) internal pure returns (uint256) {
        uint256 a0In1 =
            FullMath.mulDiv(FullMath.mulDiv(amount0, sqrtPriceX96, FixedPoint96.Q96), sqrtPriceX96, FixedPoint96.Q96);
        return a0In1 + amount1;
    }

    /// @notice Converts a token1-denominated value into token0 at `sqrtPriceX96` (rounding down).
    function toToken0(uint256 valueIn1, uint160 sqrtPriceX96) internal pure returns (uint256) {
        return
            FullMath.mulDiv(FullMath.mulDiv(valueIn1, FixedPoint96.Q96, sqrtPriceX96), FixedPoint96.Q96, sqrtPriceX96);
    }

    /// @notice Inputs needed to score one slice over one epoch. All prices are ORACLE prices.
    struct ScoreInput {
        uint160 sqrtPriceStart; // oracle sqrtP when the slice was deployed
        uint160 sqrtPriceEnd; // oracle sqrtP at the roll
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity; // liquidity the slice held over the epoch (post any pro-rata withdrawals)
        uint256 start0; // token amounts at sqrtPriceStart (scaled with withdrawals)
        uint256 start1;
        uint256 fees0; // fees earned by the slice this epoch
        uint256 fees1;
    }

    /// @notice Result of scoring a slice; all values in token1 units at the end oracle price.
    struct ScoreOutput {
        uint256 vStart; // start amounts at the start price
        uint256 vHodl; // start amounts at the end price
        uint256 vEnd; // position amounts at the end price
        uint256 vFees; // fees at the end price
        int256 excess; // vEnd + vFees - vHodl
        int256 scoreWad; // excess / vStart in WAD
    }

    /// @notice Scores a slice against holding: `(V_end + fees − V_hodl) / V_start`.
    /// @dev Token amounts depend only on the range and the two oracle prices, so a curator cannot move the score
    ///      by pushing spot. A slice with zero start value scores 0.
    function score(ScoreInput memory s) internal pure returns (ScoreOutput memory o) {
        o.vStart = value(s.start0, s.start1, s.sqrtPriceStart);
        o.vHodl = value(s.start0, s.start1, s.sqrtPriceEnd);
        (uint256 e0, uint256 e1) = amountsForLiquidity(s.sqrtPriceEnd, s.tickLower, s.tickUpper, s.liquidity);
        o.vEnd = value(e0, e1, s.sqrtPriceEnd);
        o.vFees = value(s.fees0, s.fees1, s.sqrtPriceEnd);
        o.excess = int256(o.vEnd + o.vFees) - int256(o.vHodl);
        if (o.vStart != 0) {
            // |excess| <= ~vHodl+vEnd+fees, comfortably < 2^255 / 1e18 for any realistic token supply.
            o.scoreWad = (o.excess * WAD) / int256(o.vStart);
        }
    }
}
