// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title IPriceOracle
/// @notice Price source used by NoRegret to value slices, deposits and scores. Never the pool's own spot price.
interface IPriceOracle {
    /// @notice Price of token0 in token1 raw units, as a Uniswap-style sqrtPriceX96, and its last update time.
    /// @return sqrtPriceX96 sqrt(token1 per token0) * 2^96, raw (decimal-adjusted) units
    /// @return updatedAt Timestamp of the observation; NoRegret rejects prices older than its `maxOracleAge`
    function latestSqrtPriceX96() external view returns (uint160 sqrtPriceX96, uint256 updatedAt);
}
