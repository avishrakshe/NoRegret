// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {NoRegretFixture} from "../utils/NoRegretFixture.sol";

contract SmokeTest is NoRegretFixture {
    function test_smoke_depositRollSwapRollWithdraw() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        assertGt(_c(0).liquidity, 0, "benchmark deployed");
        assertGt(_c(1).liquidity, 0, "curator deployed");
        for (uint256 i; i < 10; ++i) {
            _swap(i % 2 == 0, 1 ether);
        }
        _warpEpoch();
        _roll();
        (uint256 a0, uint256 a1) = _withdrawAll(alice);
        emit log_named_uint("a0", a0);
        emit log_named_uint("a1", a1);
        assertGt(a0 + a1, 199 ether);
    }
}
