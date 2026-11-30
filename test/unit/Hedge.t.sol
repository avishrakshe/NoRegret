// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {CuratedFee} from "../../src/libraries/CuratedFee.sol";
import {Hedge} from "../../src/libraries/Hedge.sol";
import {Test} from "forge-std/Test.sol";

contract HedgeHarness {
    function update(uint256[] memory w, int256[] memory s, bool[] memory a, uint256 eta, uint256 clip, uint256 minW)
        external
        pure
        returns (uint256[] memory)
    {
        return Hedge.update(w, s, a, eta, clip, minW);
    }

    function allocate(uint256[] memory w, bool[] memory a, uint256 f, uint256 c)
        external
        pure
        returns (uint256[] memory)
    {
        return Hedge.allocate(w, a, f, c);
    }
}

contract HedgeTest is Test {
    HedgeHarness h = new HedgeHarness();

    function _arr3(uint256 a, uint256 b, uint256 c) internal pure returns (uint256[] memory r) {
        r = new uint256[](3);
        (r[0], r[1], r[2]) = (a, b, c);
    }

    function _all(uint256 n) internal pure returns (bool[] memory r) {
        r = new bool[](n);
        for (uint256 i; i < n; ++i) {
            r[i] = true;
        }
    }

    function test_update_equalScores_keepsWeights() public view {
        int256[] memory s = new int256[](3);
        uint256[] memory w = h.update(_arr3(0.5e18, 0.3e18, 0.2e18), s, _all(3), 20e18, 0.05e18, 0);
        assertApproxEqAbs(w[0], 0.5e18, 2);
        assertApproxEqAbs(w[1], 0.3e18, 2);
        assertEq(w[0] + w[1] + w[2], 1e18);
    }

    function test_update_movesTowardWinner() public view {
        int256[] memory s = new int256[](3);
        s[1] = 0.01e18; // curator 1 beat hodl by 1%
        s[2] = -0.01e18;
        uint256[] memory w =
            h.update(_arr3(uint256(1e18) / 3, uint256(1e18) / 3, uint256(1e18) / 3), s, _all(3), 20e18, 0.05e18, 0);
        assertGt(w[1], w[0]);
        assertGt(w[0], w[2]);
        // exp(0.2)/exp(0) ratio between winner and neutral
        assertApproxEqRel(w[1] * 1e18 / w[0], 1.221402758e18, 1e12);
    }

    function test_update_clipBoundsMove() public view {
        int256[] memory s = new int256[](3);
        s[1] = 10e18; // absurd score (e.g. manipulated) is clipped to 5%
        uint256[] memory w =
            h.update(_arr3(uint256(1e18) / 3, uint256(1e18) / 3, uint256(1e18) / 3), s, _all(3), 20e18, 0.05e18, 0);
        assertApproxEqRel(w[1] * 1e18 / w[0], 2.718281828e18, 1e12, "move capped at exp(eta*clip) = e");
    }

    function test_update_minWeightKeepsLoserAlive() public view {
        int256[] memory s = new int256[](3);
        s[2] = -1e18;
        uint256[] memory w = h.update(_arr3(0.45e18, 0.45e18, 0.1e18), s, _all(3), 1000e18, 1e18, 0.01e18);
        assertGe(w[2], 0.0099e18);
        assertEq(w[0] + w[1] + w[2], 1e18);
    }

    function test_update_inactiveIsZero() public view {
        bool[] memory a = _all(3);
        a[2] = false;
        int256[] memory s = new int256[](3);
        uint256[] memory w = h.update(_arr3(0.5e18, 0.3e18, 0.2e18), s, a, 20e18, 0.05e18, 0);
        assertEq(w[2], 0);
        assertEq(w[0] + w[1], 1e18);
    }

    function test_update_revertsWhenBenchmarkInactive() public {
        bool[] memory a = _all(3);
        a[0] = false;
        vm.expectRevert(Hedge.BenchmarkInactive.selector);
        h.update(_arr3(0.5e18, 0.3e18, 0.2e18), new int256[](3), a, 20e18, 0.05e18, 0);
    }

    function test_update_revertsOnLengthMismatch() public {
        vm.expectRevert(Hedge.LengthMismatch.selector);
        h.update(_arr3(0.5e18, 0.3e18, 0.2e18), new int256[](2), _all(3), 20e18, 0.05e18, 0);
    }

    function test_allocate_proportionalWhenUnconstrained() public view {
        uint256[] memory a = h.allocate(_arr3(0.5e18, 0.3e18, 0.2e18), _all(3), 0.05e18, 0.9e18);
        assertApproxEqAbs(a[0], 0.5e18, 1e6);
        assertApproxEqAbs(a[1], 0.3e18, 1e6);
        assertEq(a[0] + a[1] + a[2], 1e18);
    }

    function test_allocate_capRedistributes() public view {
        // The case simultaneous pinning gets wrong: exact answer is (0.5, 0.25, 0.25).
        uint256[] memory a = h.allocate(_arr3(0.9e18, 0.05e18, 0.05e18), _all(3), 0.2e18, 0.5e18);
        assertEq(a[0], 0.5e18);
        assertApproxEqAbs(a[1], 0.25e18, 1);
        assertEq(a[0] + a[1] + a[2], 1e18);
    }

    function test_allocate_floorGivesTrialSlice() public view {
        uint256[] memory a = h.allocate(_arr3(0.98e18, 0.01e18, 0.01e18), _all(3), 0.1e18, 1e18);
        assertEq(a[1], 0.1e18);
        assertEq(a[2], 0.1e18);
        assertEq(a[0], 0.8e18);
    }

    function test_allocate_loneBenchmarkGetsEverything() public view {
        bool[] memory act = new bool[](3);
        act[0] = true;
        uint256[] memory a = h.allocate(_arr3(1e18, 0, 0), act, 0.05e18, 0.4e18);
        assertEq(a[0], 1e18);
        assertEq(a[1] + a[2], 0);
    }

    function test_allocate_revertsWhenBenchmarkInactive() public {
        bool[] memory act = new bool[](3);
        act[1] = true;
        vm.expectRevert(Hedge.BenchmarkInactive.selector);
        h.allocate(_arr3(0, 1e18, 0), act, 0, 1e18);
    }
}

contract CuratedFeeTest is Test {
    function test_weightedMedian_basic() public pure {
        uint24[] memory v = new uint24[](3);
        uint256[] memory w = new uint256[](3);
        (v[0], v[1], v[2]) = (3000, 500, 10000);
        (w[0], w[1], w[2]) = (0.2e18, 0.5e18, 0.3e18);
        assertEq(CuratedFee.weightedMedian(v, w, 100, 50_000, 3000), 500);
    }

    function test_weightedMedian_outlierCannotDrag() public pure {
        uint24[] memory v = new uint24[](3);
        uint256[] memory w = new uint256[](3);
        (v[0], v[1], v[2]) = (3000, 3000, 1_000_000);
        (w[0], w[1], w[2]) = (0.3e18, 0.3e18, 0.4e18);
        assertEq(CuratedFee.weightedMedian(v, w, 100, 50_000, 3000), 3000);
    }

    function test_weightedMedian_clamps() public pure {
        uint24[] memory v = new uint24[](1);
        uint256[] memory w = new uint256[](1);
        v[0] = 1;
        w[0] = 1;
        assertEq(CuratedFee.weightedMedian(v, w, 100, 50_000, 3000), 100);
        v[0] = 900_000;
        assertEq(CuratedFee.weightedMedian(v, w, 100, 50_000, 3000), 50_000);
    }

    function test_weightedMedian_zeroWeightFallsBack() public pure {
        uint24[] memory v = new uint24[](2);
        uint256[] memory w = new uint256[](2);
        assertEq(CuratedFee.weightedMedian(v, w, 100, 50_000, 3000), 3000);
    }
}
