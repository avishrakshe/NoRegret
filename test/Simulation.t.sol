// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {INoRegretHook} from "../src/interfaces/INoRegretHook.sol";
import {SleeveMath} from "../src/libraries/SleeveMath.sol";
import {NoRegretFixture} from "./utils/NoRegretFixture.sol";
import {EasyPosm} from "./utils/libraries/EasyPosm.sol";

/// @dev Minimal swapper for arbitrage (swap to a price limit) and noise trades.
contract SimSwapper is IUnlockCallback {
    IPoolManager immutable pm;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified, uint160 limit) external {
        pm.unlock(abi.encode(key, zeroForOne, amountSpecified, limit));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, bool z, int256 amt, uint160 limit) = abi.decode(data, (PoolKey, bool, int256, uint160));
        BalanceDelta d = pm.swap(key, SwapParams(z, amt, limit), "");
        _settle(key.currency0, d.amount0());
        _settle(key.currency1, d.amount1());
        return "";
    }

    function _settle(Currency c, int128 delta) internal {
        if (delta < 0) {
            pm.sync(c);
            MockERC20(Currency.unwrap(c)).transfer(address(pm), uint256(uint128(-delta)));
            pm.settle();
        } else if (delta > 0) {
            pm.take(c, address(this), uint256(uint128(delta)));
        }
    }
}

/// @dev The rest of the market: a market maker that keeps concentrated liquidity around the price (re-centred each
///      epoch), like real pools have. Without it the pool would only have thin full-range depth.
contract SimMarketMaker is IUnlockCallback {
    IPoolManager immutable pm;
    int24 public lo;
    int24 public hi;
    uint128 public liq;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function recenter(PoolKey memory key, int24 newLo, int24 newHi, uint128 newLiq) external {
        pm.unlock(abi.encode(key, newLo, newHi, newLiq));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, int24 nLo, int24 nHi, uint128 nL) = abi.decode(data, (PoolKey, int24, int24, uint128));
        if (liq != 0) pm.modifyLiquidity(key, ModifyLiquidityParams(lo, hi, -int256(uint256(liq)), 0), "");
        pm.modifyLiquidity(key, ModifyLiquidityParams(nLo, nHi, int256(uint256(nL)), 0), "");
        (lo, hi, liq) = (nLo, nHi, nL);
        _close(key.currency0);
        _close(key.currency1);
        return "";
    }

    function _close(Currency c) internal {
        int256 d = TransientStateLibrary.currencyDelta(pm, address(this), c);
        if (d < 0) {
            pm.sync(c);
            MockERC20(Currency.unwrap(c)).transfer(address(pm), uint256(-d));
            pm.settle();
        } else if (d > 0) {
            pm.take(c, address(this), uint256(d));
        }
    }
}

/// @title NoRegret backtest
/// @notice Run: `forge test --match-contract SimulationTest -vv` -> writes sim/out/epochs.csv
contract SimulationTest is NoRegretFixture {
    using EasyPosm for IPositionManager;

    uint256 constant EPOCHS = 64;
    uint256 constant SWITCH_EPOCH = 32;
    uint256 constant STEPS = 12; // 2-hour steps per 1-day epoch
    uint256 constant N = 4;

    SimSwapper swapper;
    SimMarketMaker mm;
    uint256 seed = 0xA11CE;
    int256 trueTick; // oracle ("market") tick
    int256 ema; // per-step EMA of the market tick (mean-reversion curator's anchor)
    int256 lastEpochTick;
    int256 level; // mean-reversion level of regime B
    string constant OUT = "sim/out/epochs.csv";

    address[N] curatorOwners;

    function defaultConfig() internal pure override returns (INoRegretHook.Config memory c) {
        c = super.defaultConfig();
        c.proposalCooldown = 1 hours;
        c.maxCenterDeviationTicks = 1200;
        c.maxRollDeviationTicks = 200; // rebalance swaps may move the price up to 100 ticks
        c.etaWad = 150e18;
        c.clipWad = 0.05e18;
        c.minWeightWad = 0.02e18;
        c.floorWad = 0.04e18;
        c.capWad = 0.7e18;
    }

    function setUp() public override {
        super.setUp();
        swapper = new SimSwapper(poolManager);
        token0.mint(address(swapper), 1e30);
        token1.mint(address(swapper), 1e30);
        mm = new SimMarketMaker(poolManager);
        token0.mint(address(mm), 1e30);
        token1.mint(address(mm), 1e30);
        _recenterMarketMaker();

        // the rest of the market: a third-party passive full-range LP (NoRegret is not the only liquidity)
        int24 lo = TickMath.minUsableTick(TICK_SPACING);
        int24 hi = TickMath.maxUsableTick(TICK_SPACING);
        uint128 extL = LiquidityAmounts.getLiquidityForAmounts(
            SQRT_PRICE_1_1, TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), 150 ether, 150 ether
        );
        positionManager.mint(key, lo, hi, extL, 151 ether, 151 ether, address(this), block.timestamp, "");

        _deposit(alice, 100 ether, 100 ether);
        curatorOwners[1] = makeAddr("momentum");
        curatorOwners[2] = makeAddr("meanReversion");
        curatorOwners[3] = makeAddr("trendJumper");
        _register(curatorOwners[1], -1800, 1800, 3000);
        _register(curatorOwners[2], -420, 420, 2500);
        _register(curatorOwners[3], -180, 180, 30_000);
    }

    /*////////////////////////////// RNG //////////////////////////////*/

    function _rand() internal returns (uint256) {
        seed = uint256(keccak256(abi.encode(seed)));
        return seed;
    }

    /// @dev Approximately N(0,1) in WAD via Irwin–Hall (sum of 12 uniforms − 6).
    function _gauss() internal returns (int256 z) {
        uint256 r = _rand();
        for (uint256 i; i < 12; ++i) {
            z += int256((r >> (i * 20)) & 0xFFFFF);
        }
        z = (z * 1e18) / int256(uint256(0xFFFFF)) - 6e18;
    }

    /*/////////////////////////// MARKET STEP ///////////////////////////*/

    function _step(uint256 epochIdx) internal {
        if (epochIdx < SWITCH_EPOCH) {
            // regime A: trending (GBM with drift in log-price = random walk with drift in ticks)
            trueTick += 22 + (14 * _gauss()) / 1e18;
        } else {
            // regime B: mean-reverting, more volatile, no drift (Ornstein–Uhlenbeck around `level`)
            trueTick += (-(trueTick - level) * 35) / 100 + (55 * _gauss()) / 1e18;
        }
        ema += (trueTick - ema) / 6;
        oracle.setSqrtPriceX96(TickMath.getSqrtPriceAtTick(int24(trueTick)));

        // noise traders (fee generation), then the arbitrageur restores the pool to the market price
        for (uint256 k; k < 2; ++k) {
            uint256 r = _rand();
            uint256 size = 0.5 ether + (r % 3 ether);
            swapper.swap(
                key,
                (r >> 128) & 1 == 1,
                -int256(size),
                (r >> 128) & 1 == 1 ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            );
        }
        _arbTo(TickMath.getSqrtPriceAtTick(int24(trueTick)));
        vm.warp(block.timestamp + 2 hours);
    }

    function _arbTo(uint160 target) internal {
        uint160 p = _spot();
        if (p == target) return;
        swapper.swap(key, target < p, -int256(1e30), target);
    }

    /*///////////////////////////// CURATORS /////////////////////////////*/

    function _aligned(int256 t) internal pure returns (int24) {
        int256 a = (t / TICK_SPACING) * TICK_SPACING;
        return int24(a);
    }

    function _propose(uint256 id, int256 centre, int24 halfWidth, uint24 fee) internal {
        int256 maxDev = 1080;
        if (centre > trueTick + maxDev) centre = trueTick + maxDev;
        if (centre < trueTick - maxDev) centre = trueTick - maxDev;
        int24 c = _aligned(centre);
        vm.prank(curatorOwners[id]);
        hook.proposeRange(id, c - halfWidth, c + halfWidth, fee);
    }

    function _curatorsAct() internal {
        int256 trend = trueTick - lastEpochTick;
        // 1. momentum: wide range shifted ahead of the trend
        _propose(1, trueTick + trend, 1800, 3000);
        // 2. mean reversion: narrow range anchored on the EMA (the level the price keeps returning to)
        _propose(2, ema, 420, 2500);
        // 3. trend jumper: narrow range that overshoots the last move, max fee vote (designed to be bad;
        //    the backtest shows it is not: it sits out of the market during trends and avoids LVR)
        _propose(3, trueTick + 3 * trend, 180, 30_000);
        lastEpochTick = trueTick;
    }

    /// @dev External MM: ~400 ether-equivalent concentrated in +-1500 ticks around the market price.
    function _recenterMarketMaker() internal {
        int24 c = _aligned(trueTick);
        mm.recenter(key, c - 1500, c + 1500, 2_700 ether);
    }

    /*////////////////////////////// RUN //////////////////////////////*/

    function test_simulation_regimeSwitch() public {
        vm.createDir("sim/out", true);
        vm.writeFile(OUT, "");
        vm.writeLine(OUT, _header());
        _roll(); // bootstrap epoch: deploy trial slices
        vm.writeLine(OUT, _row(0, 200 ether));
        uint256 hodl0 = 100 ether;
        uint256 hodl1 = 100 ether;
        for (uint256 e; e < EPOCHS; ++e) {
            if (e == SWITCH_EPOCH) level = trueTick;
            for (uint256 s; s < STEPS; ++s) {
                _step(e);
            }
            _curatorsAct();
            _recenterMarketMaker();
            _arbTo(TickMath.getSqrtPriceAtTick(int24(trueTick)));
            vm.warp(block.timestamp + 1 hours);
            oracle.setSqrtPriceX96(TickMath.getSqrtPriceAtTick(int24(trueTick)));
            _roll();
            vm.writeLine(OUT, _row(e + 1, SleeveMath.value(hodl0, hodl1, _spot())));
        }
        // sanity: the sim ran and the vault is solvent
        assertEq(hook.epoch(), EPOCHS + 1);
        assertGt(hook.totalValue(), 0);
        (uint256 a0, uint256 a1) = _withdrawAll(alice);
        assertGt(a0 + a1, 0, "depositor exits at the end");
    }

    function _header() internal pure returns (string memory) {
        return string.concat(
            "epoch,regime,tick,nav,hodl,fee,idleValue,", "w0,w1,w2,w3,a0,a1,a2,a3,s0,s1,s2,s3,lo1,hi1,lo2,hi2,lo3,hi3"
        );
    }

    function _row(uint256 e, uint256 hodlValue) internal view returns (string memory r) {
        (uint256 i0, uint256 i1) = hook.idleBalances();
        r = string.concat(
            vm.toString(e),
            ",",
            e <= SWITCH_EPOCH ? "trend" : "range",
            ",",
            vm.toString(trueTick),
            ",",
            vm.toString(hook.totalValue()),
            ",",
            vm.toString(hodlValue),
            ",",
            vm.toString(uint256(hook.curatedFee())),
            ",",
            vm.toString(SleeveMath.value(i0, i1, _spot()))
        );
        for (uint256 i; i < N; ++i) {
            r = string.concat(r, ",", vm.toString(hook.getCurator(i).weight));
        }
        for (uint256 i; i < N; ++i) {
            r = string.concat(r, ",", vm.toString(hook.getCurator(i).alloc));
        }
        for (uint256 i; i < N; ++i) {
            r = string.concat(r, ",", vm.toString(hook.getCurator(i).lastScore));
        }
        for (uint256 i = 1; i < N; ++i) {
            INoRegretHook.Curator memory c = hook.getCurator(i);
            r = string.concat(r, ",", vm.toString(int256(c.tickLower)), ",", vm.toString(int256(c.tickUpper)));
        }
    }
}
