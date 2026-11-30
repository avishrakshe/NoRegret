// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FixedPoint128} from "@uniswap/v4-core/src/libraries/FixedPoint128.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {NoRegretHook} from "../NoRegretHook.sol";
import {INoRegretHook} from "../interfaces/INoRegretHook.sol";
import {SleeveMath} from "../libraries/SleeveMath.sol";

/// @title NoRegretLens
/// @notice Read-only helpers for the frontend and agents (previews, uncollected fees, all curators in one call).
/// @dev Reads PoolManager state with StateLibrary (extsload); never changes state.
contract NoRegretLens {
    using StateLibrary for IPoolManager;

    uint256 internal constant VIRTUAL_SHARES = 1e3;
    uint256 internal constant VIRTUAL_ASSETS = 1;

    /// @notice One row of the leaderboard.
    struct CuratorView {
        uint256 id;
        INoRegretHook.Curator c;
        uint256 value; // slice value at the oracle price incl. uncollected fees (token1 units)
        uint256 fees0; // uncollected fees
        uint256 fees1;
    }

    /// @notice All curator slots with live values.
    function curators(NoRegretHook hook) external view returns (CuratorView[] memory out) {
        uint256 n = hook.curatorCount();
        out = new CuratorView[](n);
        (uint160 p,) = hook.oracle().latestSqrtPriceX96();
        for (uint256 i; i < n; ++i) {
            INoRegretHook.Curator memory c = hook.getCurator(i);
            (uint256 f0, uint256 f1) = uncollectedFees(hook, i);
            (uint256 a0, uint256 a1) = SleeveMath.amountsForLiquidity(p, c.tickLower, c.tickUpper, c.liquidity);
            out[i] = CuratorView(i, c, SleeveMath.value(a0 + f0, a1 + f1, p), f0, f1);
        }
    }

    /// @notice Fees accrued to slice `id` and not yet collected (exact v4 fee-growth maths).
    function uncollectedFees(NoRegretHook hook, uint256 id) public view returns (uint256 f0, uint256 f1) {
        INoRegretHook.Curator memory c = hook.getCurator(id);
        IPoolManager pm = hook.poolManager();
        PoolId pid = hook.poolId();
        (uint128 liq, uint256 last0, uint256 last1) =
            pm.getPositionInfo(pid, address(hook), c.tickLower, c.tickUpper, bytes32(id));
        if (liq == 0) return (0, 0);
        (uint256 in0, uint256 in1) = pm.getFeeGrowthInside(pid, c.tickLower, c.tickUpper);
        unchecked {
            f0 = FullMath.mulDiv(in0 - last0, liq, FixedPoint128.Q128);
            f1 = FullMath.mulDiv(in1 - last1, liq, FixedPoint128.Q128);
        }
    }

    /// @notice Token amounts a withdrawal of `shares` would return at the current spot price.
    function previewWithdraw(NoRegretHook hook, uint256 shares) external view returns (uint256 a0, uint256 a1) {
        uint256 denom = hook.totalSupply() + VIRTUAL_SHARES;
        (uint160 sp,,,) = hook.poolManager().getSlot0(hook.poolId());
        uint256 n = hook.curatorCount();
        for (uint256 i; i < n; ++i) {
            INoRegretHook.Curator memory c = hook.getCurator(i);
            if (c.liquidity == 0) continue;
            uint128 dL = uint128(FullMath.mulDiv(c.liquidity, shares, denom));
            (uint256 x, uint256 y) = SleeveMath.amountsForLiquidity(sp, c.tickLower, c.tickUpper, dL);
            (uint256 f0, uint256 f1) = uncollectedFees(hook, i);
            a0 += x + FullMath.mulDiv(f0, shares, denom);
            a1 += y + FullMath.mulDiv(f1, shares, denom);
        }
        (uint256 i0, uint256 i1) = hook.idleBalances();
        a0 += FullMath.mulDiv(i0, shares, denom);
        a1 += FullMath.mulDiv(i1, shares, denom);
    }

    /// @notice Shares a deposit of (amount0, amount1) would mint now.
    function previewDeposit(NoRegretHook hook, uint256 amount0, uint256 amount1) external view returns (uint256) {
        (uint160 p,) = hook.oracle().latestSqrtPriceX96();
        return FullMath.mulDiv(
            SleeveMath.value(amount0, amount1, p),
            hook.totalSupply() + VIRTUAL_SHARES,
            hook.totalValue() + VIRTUAL_ASSETS
        );
    }

    /// @notice Pool spot state for the UI.
    function spot(NoRegretHook hook) external view returns (uint160 sqrtPriceX96, int24 tick, uint128 liquidity) {
        IPoolManager pm = hook.poolManager();
        PoolId pid = hook.poolId();
        (sqrtPriceX96, tick,,) = pm.getSlot0(pid);
        liquidity = pm.getLiquidity(pid);
    }
}
