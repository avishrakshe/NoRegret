// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

/// @title Hedge
/// @notice Exponential-weights ("Hedge", Freund & Schapire 1997) update over curator slices, plus a capital
///         allocation step with a trial floor and a concentration cap.
/// @dev Weights and allocations are WAD fractions over the ACTIVE slots and always sum to exactly 1e18
///      (rounding dust goes to slot 0, the passive benchmark, which is always active).
///      A minimum weight keeps every active curator recoverable; this is the "fixed-share" variant
///      (Herbster & Warmuth 1998), which tracks a best expert that changes over time (regime switches).
library Hedge {
    using FixedPointMathLib for uint256;

    uint256 internal constant WAD = 1e18;
    /// @notice Maximum number of slots (curators incl. the benchmark).
    uint256 internal constant MAX_SLOTS = 8;

    error BenchmarkInactive();
    error LengthMismatch();

    /// @notice Hedge step: `w_i ← w_i · exp(η · clip(score_i))`, renormalise, apply `minWeight`, renormalise.
    /// @param weights Current WAD weights (inactive slots ignored, set to 0 in the output).
    /// @param scores Per-slot score in WAD (e.g. 0.01e18 = +1% excess return vs hodl).
    /// @param active Which slots participate.
    /// @param etaWad Learning rate η in WAD.
    /// @param clipWad Scores are clipped to [-clip, +clip] before exponentiation (bounds the per-epoch move).
    /// @param minWeightWad Floor on every active weight after normalisation (fixed-share mixing).
    function update(
        uint256[] memory weights,
        int256[] memory scores,
        bool[] memory active,
        uint256 etaWad,
        uint256 clipWad,
        uint256 minWeightWad
    ) internal pure returns (uint256[] memory out) {
        uint256 n = weights.length;
        if (scores.length != n || active.length != n) revert LengthMismatch();
        if (n == 0 || !active[0]) revert BenchmarkInactive();
        out = new uint256[](n);
        int256 clip = int256(clipWad);
        for (uint256 i; i < n; ++i) {
            if (!active[i]) continue;
            int256 s = scores[i];
            if (s > clip) s = clip;
            else if (s < -clip) s = -clip;
            // x = η·s in WAD; |x| <= η·clip which the hook bounds at construction (<= 20e18).
            int256 x = (int256(etaWad) * s) / int256(WAD);
            uint256 w = weights[i] == 0 ? minWeightWad : weights[i];
            out[i] = w.mulWad(uint256(FixedPointMathLib.expWad(x)));
            if (out[i] == 0) out[i] = 1;
        }
        _normalize(out, active);
        if (minWeightWad != 0) {
            bool lifted;
            for (uint256 i; i < n; ++i) {
                if (active[i] && out[i] < minWeightWad) {
                    out[i] = minWeightWad;
                    lifted = true;
                }
            }
            if (lifted) _normalize(out, active);
        }
    }

    /// @notice Maps weights to capital allocations with a floor and a cap (both WAD fractions).
    /// @dev Iterative clamping: slots that fall outside [floor, cap] are pinned there and the remaining mass is
    ///      shared pro-rata to weight among free slots; at most `n` rounds. Infeasible bounds are relaxed to the
    ///      uniform allocation (e.g. a lone curator with cap 50% still gets 100%).
    function allocate(uint256[] memory weights, bool[] memory active, uint256 floorWad, uint256 capWad)
        internal
        pure
        returns (uint256[] memory alloc)
    {
        uint256 n = weights.length;
        if (active.length != n) revert LengthMismatch();
        if (n == 0 || !active[0]) revert BenchmarkInactive();
        alloc = new uint256[](n);
        uint256 nActive;
        for (uint256 i; i < n; ++i) {
            if (active[i]) ++nActive;
        }
        uint256 uniform = WAD / nActive;
        if (floorWad > uniform) floorWad = uniform;
        if (capWad < uniform) capWad = FixedPointMathLib.divUp(WAD, nActive);
        if (capWad < floorWad) capWad = floorWad;

        // The exact solution is alloc_i = clamp(λ·w_i, floor, cap) with Σ alloc = 1. The sum is continuous and
        // non-decreasing in λ, from nActive·floor <= 1 (λ = 0) to nActive·cap >= 1 (λ large), so bisect on λ.
        uint256 minW = type(uint256).max;
        for (uint256 i; i < n; ++i) {
            if (active[i] && _w(weights[i]) < minW) minW = _w(weights[i]);
        }
        uint256 lo;
        uint256 hi = capWad.mulDiv(WAD, minW) + 1; // at hi every slot is at its cap
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) >> 1;
            if (_sumAt(weights, active, mid, floorWad, capWad) <= WAD) lo = mid;
            else hi = mid;
        }
        _assign(alloc, weights, active, lo, floorWad, capWad);
    }

    /// @dev Writes clamp(λ·w_i, floor, cap) and pushes the few-wei rounding residual onto an unclamped slot.
    function _assign(
        uint256[] memory alloc,
        uint256[] memory weights,
        bool[] memory active,
        uint256 lambda,
        uint256 floorWad,
        uint256 capWad
    ) private pure {
        uint256 sum;
        uint256 freeSlot;
        bool found;
        for (uint256 i; i < weights.length; ++i) {
            if (!active[i]) continue;
            uint256 a = _w(weights[i]).mulDiv(lambda, WAD);
            if (a <= floorWad) {
                a = floorWad;
            } else if (a >= capWad) {
                a = capWad;
            } else if (!found) {
                (freeSlot, found) = (i, true);
            }
            alloc[i] = a;
            sum += a;
        }
        if (sum < WAD) alloc[freeSlot] += WAD - sum;
        else if (sum > WAD) alloc[freeSlot] -= sum - WAD;
    }

    /// @dev Σ clamp(λ·w_i, floor, cap) over active slots.
    function _sumAt(uint256[] memory weights, bool[] memory active, uint256 lambda, uint256 floorWad, uint256 capWad)
        private
        pure
        returns (uint256 sum)
    {
        for (uint256 i; i < weights.length; ++i) {
            if (!active[i]) continue;
            uint256 a = _w(weights[i]).mulDiv(lambda, WAD);
            sum += a < floorWad ? floorWad : (a > capWad ? capWad : a);
        }
    }

    /// @dev Zero weights are treated as 1 wei so every active slot stays allocatable.
    function _w(uint256 w) private pure returns (uint256) {
        return w == 0 ? 1 : w;
    }

    /// @dev Scales active entries so they sum to exactly WAD.
    function _normalize(uint256[] memory w, bool[] memory active) private pure {
        uint256 sum;
        uint256 n = w.length;
        for (uint256 i; i < n; ++i) {
            if (active[i]) sum += w[i];
        }
        for (uint256 i; i < n; ++i) {
            w[i] = active[i] ? w[i].mulDiv(WAD, sum) : 0;
        }
        _fixDust(w, active);
    }

    /// @dev Pushes the rounding residual onto slot 0 (always active) so the sum is exactly WAD.
    function _fixDust(uint256[] memory w, bool[] memory active) private pure {
        uint256 sum;
        uint256 n = w.length;
        for (uint256 i; i < n; ++i) {
            if (active[i]) sum += w[i];
            else w[i] = 0;
        }
        if (sum < WAD) w[0] += WAD - sum;
        else if (sum > WAD) w[0] -= sum - WAD;
    }
}
