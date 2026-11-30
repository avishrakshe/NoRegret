// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {CuratedFee} from "../../src/libraries/CuratedFee.sol";
import {Hedge} from "../../src/libraries/Hedge.sol";
import {Test} from "forge-std/Test.sol";

contract HedgeFuzzTest is Test {
    uint256 constant WAD = 1e18;

    function _setup(uint256[8] memory rawW, int256[8] memory rawS, uint8 mask, uint8 nSeed)
        internal
        pure
        returns (uint256[] memory w, int256[] memory s, bool[] memory a, uint256 nActive)
    {
        uint256 n = bound(nSeed, 1, 8);
        w = new uint256[](n);
        s = new int256[](n);
        a = new bool[](n);
        uint256 sum;
        for (uint256 i; i < n; ++i) {
            a[i] = i == 0 || (mask >> i) & 1 == 1;
            if (!a[i]) continue;
            ++nActive;
            w[i] = bound(rawW[i], 1e9, 1e18);
            sum += w[i];
            s[i] = bound(rawS[i], -1e18, 1e18);
        }
        for (uint256 i; i < n; ++i) {
            if (a[i]) w[i] = w[i] * WAD / sum;
        }
    }

    function testFuzz_update_invariants(
        uint256[8] memory rawW,
        int256[8] memory rawS,
        uint8 mask,
        uint8 nSeed,
        uint256 eta
    ) public pure {
        (uint256[] memory w, int256[] memory s, bool[] memory a,) = _setup(rawW, rawS, mask, nSeed);
        eta = bound(eta, 0, 200e18);
        uint256 minW = 1e15;
        uint256[] memory out = Hedge.update(w, s, a, eta, 0.1e18, minW);
        uint256 sum;
        for (uint256 i; i < out.length; ++i) {
            if (a[i]) {
                assertGt(out[i], 0, "active weight positive");
                assertGe(out[i], minW * 99 / 100, "min weight (after renormalisation)");
            } else {
                assertEq(out[i], 0, "inactive weight zero");
            }
            sum += out[i];
        }
        assertEq(sum, WAD, "weights sum to 1");
        assertGt(out[0], 0, "benchmark never removed");
    }

    function testFuzz_update_orderFollowsScore(int256 s1, int256 s2) public pure {
        s1 = bound(s1, -0.1e18, 0.1e18);
        s2 = bound(s2, -0.1e18, 0.1e18);
        uint256[] memory w = new uint256[](3);
        (w[0], w[1], w[2]) = (WAD / 3, WAD / 3, WAD - 2 * (WAD / 3));
        int256[] memory s = new int256[](3);
        (s[1], s[2]) = (s1, s2);
        bool[] memory a = new bool[](3);
        (a[0], a[1], a[2]) = (true, true, true);
        uint256[] memory out = Hedge.update(w, s, a, 20e18, 0.1e18, 0);
        if (s1 > s2) assertGe(out[1] + 2, out[2]);
        if (s2 > s1) assertGe(out[2] + 2, out[1]);
    }

    function testFuzz_allocate_invariants(uint256[8] memory rawW, uint8 mask, uint8 nSeed, uint256 floorW, uint256 capW)
        public
        pure
    {
        int256[8] memory noScores;
        (uint256[] memory w,, bool[] memory a, uint256 nActive) = _setup(rawW, noScores, mask, nSeed);
        floorW = bound(floorW, 0, WAD / nActive);
        capW = bound(capW, (WAD + nActive - 1) / nActive, WAD);
        if (capW < floorW) capW = floorW;
        _checkAlloc(w, a, Hedge.allocate(w, a, floorW, capW), floorW, capW);
    }

    function _checkAlloc(uint256[] memory w, bool[] memory a, uint256[] memory alloc, uint256 floorW, uint256 capW)
        internal
        pure
    {
        uint256 sum;
        for (uint256 i; i < alloc.length; ++i) {
            if (a[i]) {
                assertGe(alloc[i] + 8, floorW, "floor respected");
                assertLe(alloc[i], capW + 8, "cap respected");
            } else {
                assertEq(alloc[i], 0);
            }
            sum += alloc[i];
        }
        assertEq(sum, WAD, "allocations sum to 1");
        // Order preservation: more weight never means (materially) less capital.
        for (uint256 i; i < alloc.length; ++i) {
            for (uint256 j; j < alloc.length; ++j) {
                if (a[i] && a[j] && w[i] > w[j]) assertGe(alloc[i] + 8, alloc[j], "monotone");
            }
        }
    }

    /// Brute-force reference: smallest vote v with weight(votes <= v) * 2 >= total.
    function testFuzz_weightedMedian_matchesReference(uint24[8] memory rv, uint64[8] memory rw, uint8 nSeed)
        public
        pure
    {
        uint256 n = bound(nSeed, 1, 8);
        uint24[] memory v = new uint24[](n);
        uint256[] memory w = new uint256[](n);
        uint256 total;
        for (uint256 i; i < n; ++i) {
            v[i] = uint24(bound(rv[i], 0, 1_000_000));
            w[i] = rw[i];
            total += w[i];
        }
        uint24 got = CuratedFee.weightedMedian(v, w, 0, 1_000_000, 3000);
        assertEq(got, total == 0 ? 3000 : _refMedian(v, w, total));
    }

    function _refMedian(uint24[] memory v, uint256[] memory w, uint256 total) internal pure returns (uint24 ref) {
        ref = type(uint24).max;
        for (uint256 i; i < v.length; ++i) {
            uint256 below;
            for (uint256 j; j < v.length; ++j) {
                if (v[j] <= v[i]) below += w[j];
            }
            if (below * 2 >= total && v[i] < ref) ref = v[i];
        }
    }
}
