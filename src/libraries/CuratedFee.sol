// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title CuratedFee
/// @notice The pool's swap fee is the capital-weighted median of curators' fee votes, clamped to bounds.
/// @dev A weighted median (not a mean) means no curator can drag the fee with an extreme vote unless it controls
///      half the capital, and the cap on allocation keeps any single curator below that.
library CuratedFee {
    /// @notice Capital-weighted median of `votes`, clamped to `[minFee, maxFee]`.
    /// @param votes Fee votes in hundredths of a bip (pips, 1e6 = 100%).
    /// @param weights Capital weight of each vote (any unit); zero-weight votes are ignored.
    /// @param fallbackFee Returned (clamped) when the total weight is zero.
    function weightedMedian(
        uint24[] memory votes,
        uint256[] memory weights,
        uint24 minFee,
        uint24 maxFee,
        uint24 fallbackFee
    ) internal pure returns (uint24 fee) {
        uint256 n = votes.length;
        // Insertion sort of indices by vote (n <= 8, so O(n^2) is cheap and bounded).
        uint256[] memory idx = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            idx[i] = i;
        }
        for (uint256 i = 1; i < n; ++i) {
            uint256 cur = idx[i];
            uint256 j = i;
            while (j > 0 && votes[idx[j - 1]] > votes[cur]) {
                idx[j] = idx[j - 1];
                --j;
            }
            idx[j] = cur;
        }
        uint256 total;
        for (uint256 i; i < n; ++i) {
            total += weights[i];
        }
        fee = fallbackFee;
        if (total != 0) {
            uint256 cum;
            for (uint256 k; k < n; ++k) {
                cum += weights[idx[k]];
                if (cum * 2 >= total) {
                    fee = votes[idx[k]];
                    break;
                }
            }
        }
        if (fee < minFee) fee = minFee;
        if (fee > maxFee) fee = maxFee;
    }
}
