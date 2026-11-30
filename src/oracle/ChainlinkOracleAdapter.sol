// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

/// @notice Minimal Chainlink AggregatorV3 interface.
interface AggregatorV3Interface {
    function decimals() external view returns (uint8);
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}

/// @title ChainlinkOracleAdapter
/// @notice Converts a Chainlink "base/quote" feed into the pool's sqrtPriceX96 (token1 per token0, raw units).
/// @dev If the feed quotes token0 in token1 (e.g. ETH/USD for a WETH/USDC pool) set `invert = false`;
///      if it quotes token1 in token0 set `invert = true`. Staleness is enforced by the hook (`maxOracleAge`),
///      round completeness and positivity are enforced here.
contract ChainlinkOracleAdapter is IPriceOracle {
    AggregatorV3Interface public immutable feed;
    bool public immutable invert;
    uint256 internal immutable numScale; // 10^(token1Decimals) or 10^(feedDecimals + token1Decimals)
    uint256 internal immutable denScale; // 10^(feedDecimals + token0Decimals) or 10^(token0Decimals)

    error InvalidAnswer();
    error IncompleteRound();
    error DecimalsTooLarge();

    constructor(AggregatorV3Interface feed_, uint8 token0Decimals, uint8 token1Decimals, bool invert_) {
        uint8 fd = feed_.decimals();
        if (fd > 18 || token0Decimals > 18 || token1Decimals > 18) revert DecimalsTooLarge();
        feed = feed_;
        invert = invert_;
        if (!invert_) {
            // price1per0 = answer * 10^d1 / (10^fd * 10^d0)
            numScale = 10 ** token1Decimals;
            denScale = 10 ** (uint256(fd) + token0Decimals);
        } else {
            // price1per0 = 10^fd * 10^d1 / (answer * 10^d0)
            numScale = 10 ** (uint256(fd) + token1Decimals);
            denScale = 10 ** token0Decimals;
        }
    }

    /// @inheritdoc IPriceOracle
    function latestSqrtPriceX96() external view returns (uint160 sqrtPriceX96, uint256 updatedAt) {
        (uint80 roundId, int256 answer,, uint256 ts, uint80 answeredInRound) = feed.latestRoundData();
        if (answer <= 0) revert InvalidAnswer();
        if (answeredInRound < roundId) revert IncompleteRound();
        uint256 priceX192;
        if (!invert) {
            priceX192 = FullMath.mulDiv(uint256(answer) * numScale, 1 << 192, denScale);
        } else {
            priceX192 = FullMath.mulDiv(numScale, 1 << 192, uint256(answer) * denScale);
        }
        uint256 s = FixedPointMathLib.sqrt(priceX192);
        if (s < TickMath.MIN_SQRT_PRICE || s >= TickMath.MAX_SQRT_PRICE) revert InvalidAnswer();
        return (uint160(s), ts);
    }
}
