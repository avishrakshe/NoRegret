// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {NoRegretHook} from "../../src/NoRegretHook.sol";
import {INoRegretHook} from "../../src/interfaces/INoRegretHook.sol";
import {IPriceOracle} from "../../src/interfaces/IPriceOracle.sol";
import {MockOracle} from "../../src/oracle/MockOracle.sol";
import {BaseTest} from "./BaseTest.sol";

/// @notice Deploys v4 + tokens + oracle + NoRegret (at a flag-mined address) + pool, with helpers.
abstract contract NoRegretFixture is BaseTest {
    using StateLibrary for *;

    Currency internal currency0;
    Currency internal currency1;
    MockERC20 internal token0;
    MockERC20 internal token1;
    MockOracle internal oracle;
    NoRegretHook internal hook;
    PoolKey internal key;
    PoolId internal poolId;

    int24 internal constant TICK_SPACING = 60;
    uint160 internal constant SQRT_PRICE_1_1 = 79228162514264337593543950336;
    uint160 internal constant HOOK_FLAGS = uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG);

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal keeper = makeAddr("keeper");
    address internal curatorA = makeAddr("curatorA");
    address internal curatorB = makeAddr("curatorB");

    function defaultConfig() internal pure virtual returns (INoRegretHook.Config memory c) {
        c.epochLength = 1 days;
        c.proposalCooldown = 1 hours;
        c.maxOracleAge = 3 days;
        c.minWidthTicks = 120;
        c.maxCenterDeviationTicks = 600;
        c.maxRollDeviationTicks = 100;
        c.maxDepositDeviationTicks = 100;
        c.minFee = 100;
        c.maxFee = 30_000;
        c.defaultFee = 3000;
        c.perfFeeBps = 1000;
        c.keeperFeeBps = 100;
        c.etaWad = 20e18;
        c.clipWad = 0.05e18;
        c.minWeightWad = 0.01e18;
        c.floorWad = 0.05e18;
        c.capWad = 0.6e18;
        c.minBondShares = 0;
        c.minFirstDeposit = 1e15;
    }

    function setUp() public virtual {
        deployArtifactsAndLabel();
        (currency0, currency1) = deployCurrencyPair();
        token0 = MockERC20(Currency.unwrap(currency0));
        token1 = MockERC20(Currency.unwrap(currency1));
        oracle = new MockOracle(SQRT_PRICE_1_1);
        hook = _deployHook(oracle, defaultConfig(), address(HOOK_FLAGS ^ (uint160(0x4444) << 144)));
        poolId = hook.initializePool(currency0, currency1, TICK_SPACING, SQRT_PRICE_1_1);
        key = hook.poolKey();
        vm.label(address(hook), "NoRegretHook");

        address[5] memory users = [alice, bob, keeper, curatorA, curatorB];
        for (uint256 i; i < users.length; ++i) {
            token0.mint(users[i], 1_000_000 ether);
            token1.mint(users[i], 1_000_000 ether);
            vm.startPrank(users[i]);
            token0.approve(address(hook), type(uint256).max);
            token1.approve(address(hook), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _deployHook(IPriceOracle o, INoRegretHook.Config memory cfg, address at)
        internal
        returns (NoRegretHook h)
    {
        deployCodeTo("NoRegretHook.sol:NoRegretHook", abi.encode(poolManager, o, address(this), cfg), at);
        h = NoRegretHook(at);
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    function _deposit(address who, uint256 a0, uint256 a1) internal returns (uint256 shares) {
        vm.prank(who);
        shares = hook.deposit(a0, a1, 0, who);
    }

    function _withdrawAll(address who) internal returns (uint256 a0, uint256 a1) {
        uint256 s = hook.balanceOf(who);
        vm.prank(who);
        (a0, a1) = hook.withdraw(s, 0, 0, who);
    }

    function _register(address who, int24 lo, int24 hi, uint24 fee) internal returns (uint256 id) {
        vm.prank(who);
        id = hook.registerCurator(0, "ipfs://curator", lo, hi, fee);
    }

    function _roll() internal {
        vm.prank(keeper);
        hook.rollEpoch();
    }

    function _warpEpoch() internal {
        vm.warp(block.timestamp + hook.config().epochLength);
        oracle.setSqrtPriceX96(_spot()); // keep the oracle fresh
    }

    /// @dev Swap through the canonical v4 router (generates fees for in-range slices).
    function _swap(bool zeroForOne, uint256 amountIn) internal returns (BalanceDelta d) {
        d = swapRouter.swapExactTokensForTokens({
            amountIn: amountIn,
            amountOutMin: 0,
            zeroForOne: zeroForOne,
            poolKey: key,
            hookData: "",
            receiver: address(this),
            deadline: block.timestamp + 1
        });
    }

    function _spot() internal view returns (uint160 p) {
        (p,,,) = poolManager.getSlot0(poolId);
    }

    function _spotTick() internal view returns (int24 t) {
        (, t,,) = poolManager.getSlot0(poolId);
    }

    /// @dev Points the oracle at the current pool price (what an arbitraged market would show).
    function _syncOracle() internal {
        oracle.setSqrtPriceX96(_spot());
    }

    function _c(uint256 id) internal view returns (INoRegretHook.Curator memory) {
        return hook.getCurator(id);
    }

    function _alignedAround(int24 centre, int24 halfWidth) internal pure returns (int24 lo, int24 hi) {
        int24 c = (centre / TICK_SPACING) * TICK_SPACING;
        lo = c - halfWidth;
        hi = c + halfWidth;
    }
}
