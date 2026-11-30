// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Test} from "forge-std/Test.sol";

import {AggregatorV3Interface, ChainlinkOracleAdapter} from "../../src/oracle/ChainlinkOracleAdapter.sol";

contract MockAggregator is AggregatorV3Interface {
    uint8 public decimals;
    int256 public answer;
    uint80 public round = 1;
    uint80 public answeredIn = 1;
    uint256 public updatedAt;

    constructor(uint8 d) {
        decimals = d;
    }

    function set(int256 a, uint80 r, uint80 ar) external {
        (answer, round, answeredIn, updatedAt) = (a, r, ar, block.timestamp);
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (round, answer, updatedAt, updatedAt, answeredIn);
    }
}

contract ChainlinkOracleAdapterTest is Test {
    function test_weth_usdc_price() public {
        // ETH/USD feed (8 dec) quoting token0 = WETH (18 dec) in token1 = USDC (6 dec): raw price 3000e6/1e18 = 3e-9
        MockAggregator feed = new MockAggregator(8);
        feed.set(3000e8, 1, 1);
        ChainlinkOracleAdapter a = new ChainlinkOracleAdapter(feed, 18, 6, false);
        (uint160 p, uint256 ts) = a.latestSqrtPriceX96();
        assertEq(ts, block.timestamp);
        int24 tick = TickMath.getTickAtSqrtPrice(p);
        // ln(3e-9)/ln(1.0001) = -196,257.x
        assertApproxEqAbs(int256(tick), -196_258, 2);
    }

    function test_inverted_feed() public {
        // feed quotes token1 in token0: 1 token1 = 2 token0  ->  token1 per token0 = 0.5
        MockAggregator feed = new MockAggregator(8);
        feed.set(2e8, 1, 1);
        ChainlinkOracleAdapter a = new ChainlinkOracleAdapter(feed, 18, 18, true);
        (uint160 p,) = a.latestSqrtPriceX96();
        assertApproxEqAbs(int256(TickMath.getTickAtSqrtPrice(p)), -6932, 2); // ln(0.5)/ln(1.0001)
    }

    function test_reverts_on_bad_rounds_and_answers() public {
        MockAggregator feed = new MockAggregator(8);
        ChainlinkOracleAdapter a = new ChainlinkOracleAdapter(feed, 18, 18, false);
        feed.set(0, 1, 1);
        vm.expectRevert(ChainlinkOracleAdapter.InvalidAnswer.selector);
        a.latestSqrtPriceX96();
        feed.set(1e8, 5, 4);
        vm.expectRevert(ChainlinkOracleAdapter.IncompleteRound.selector);
        a.latestSqrtPriceX96();
    }

    function test_rejects_large_decimals() public {
        MockAggregator feed = new MockAggregator(19);
        vm.expectRevert(ChainlinkOracleAdapter.DecimalsTooLarge.selector);
        new ChainlinkOracleAdapter(feed, 18, 18, false);
    }
}
