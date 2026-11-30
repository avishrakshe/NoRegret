// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {CommonBase} from "forge-std/Base.sol";
import {StdCheats} from "forge-std/StdCheats.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {IUniswapV4Router04} from "hookmate/interfaces/router/IUniswapV4Router04.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {NoRegretHook} from "../../src/NoRegretHook.sol";
import {INoRegretHook} from "../../src/interfaces/INoRegretHook.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {MockOracle} from "../../src/oracle/MockOracle.sol";
import {NoRegretLens} from "../../src/periphery/NoRegretLens.sol";
import {NoRegretFixture} from "../utils/NoRegretFixture.sol";

contract NoRegretHandler is CommonBase, StdCheats, StdUtils {
    using StateLibrary for IPoolManager;

    NoRegretHook public hook;
    MockOracle public oracle;
    IUniswapV4Router04 public router;
    IPoolManager public pm;
    MockERC20 public t0;
    MockERC20 public t1;
    PoolKey public key;
    address[] public actors;
    address[] public curators;

    uint256 public rolls;
    uint256 public failedRolls;
    uint256 public totalRollsSeen;

    constructor(
        NoRegretHook _hook,
        MockOracle _oracle,
        IUniswapV4Router04 _router,
        IPoolManager _pm,
        MockERC20 _t0,
        MockERC20 _t1,
        address[] memory _actors,
        address[] memory _curators
    ) {
        (hook, oracle, router, pm, t0, t1) = (_hook, _oracle, _router, _pm, _t0, _t1);
        key = _hook.poolKey();
        actors = _actors;
        curators = _curators;
        t0.mint(address(this), 1e30);
        t1.mint(address(this), 1e30);
        t0.approve(address(router), type(uint256).max);
        t1.approve(address(router), type(uint256).max);
    }

    function _spot() internal view returns (uint160 p, int24 t) {
        (p, t,,) = pm.getSlot0(hook.poolId());
    }

    function deposit(uint256 who, uint256 a0, uint256 a1) external {
        address a = actors[who % actors.length];
        a0 = bound(a0, 0, 50 ether);
        a1 = bound(a1, 0, 50 ether);
        if (a0 + a1 < 1e12) return;
        (uint160 p,) = _spot();
        oracle.setSqrtPriceX96(p);
        vm.prank(a);
        try hook.deposit(a0, a1, 0, a) {} catch {}
    }

    function withdraw(uint256 who, uint256 frac) external {
        address a = actors[who % actors.length];
        uint256 bal = hook.balanceOf(a);
        if (bal == 0) return;
        uint256 s = bound(frac, 1, bal);
        vm.prank(a);
        hook.withdraw(s, 0, 0, a); // must never revert
    }

    function swap(bool zeroForOne, uint256 amount) external {
        amount = bound(amount, 1e9, 5 ether);
        try router.swapExactTokensForTokens(amount, 0, zeroForOne, key, "", address(this), block.timestamp + 1) {}
            catch {}
        (uint160 p,) = _spot();
        oracle.setSqrtPriceX96(p); // arbitrage-consistent oracle
    }

    function propose(uint256 who, int24 centreOff, uint24 halfWidth, uint24 fee) external {
        uint256 id = 1 + who % curators.length;
        vm.warp(block.timestamp + 1 hours);
        (uint160 p, int24 t) = _spot();
        oracle.setSqrtPriceX96(p);
        int24 c = (t / 60) * 60 + int24(bound(centreOff, -5, 5)) * 60;
        int24 hw = int24(uint24(bound(halfWidth, 1, 40))) * 60;
        fee = uint24(bound(fee, 100, 30_000));
        vm.prank(curators[id - 1]);
        try hook.proposeRange(id, c - hw, c + hw, fee) {} catch {}
    }

    function roll(uint256 warp) external {
        vm.warp(block.timestamp + bound(warp, 1 days, 3 days));
        (uint160 p,) = _spot();
        oracle.setSqrtPriceX96(p);
        try hook.rollEpoch() {
            rolls++;
        } catch {
            failedRolls++;
        }
        totalRollsSeen = rolls;
    }

    function actorsLength() external view returns (uint256) {
        return actors.length;
    }

    function curatorsLength() external view returns (uint256) {
        return curators.length;
    }
}

contract NoRegretInvariantTest is NoRegretFixture {
    using StateLibrary for IPoolManager;

    NoRegretHandler handler;
    NoRegretLens lens;
    address[] actors;
    address[] curatorAddrs;

    function setUp() public override {
        super.setUp();
        actors.push(alice);
        actors.push(bob);
        actors.push(makeAddr("carol"));
        token0.mint(actors[2], 1_000_000 ether);
        token1.mint(actors[2], 1_000_000 ether);
        vm.startPrank(actors[2]);
        token0.approve(address(hook), type(uint256).max);
        token1.approve(address(hook), type(uint256).max);
        vm.stopPrank();

        _deposit(alice, 50 ether, 50 ether);
        // curators are fresh addresses holding NO tokens
        for (uint256 i; i < 3; ++i) {
            address c = makeAddr(string.concat("inv-curator-", vm.toString(i)));
            curatorAddrs.push(c);
            int24 hw = int24(int256(1 + i)) * 600;
            _register(c, -hw, hw, uint24(500 * (i + 1)));
        }
        _roll();

        handler = new NoRegretHandler(hook, oracle, swapRouter, poolManager, token0, token1, actors, curatorAddrs);
        oracle.setPusher(address(handler), true);
        lens = new NoRegretLens();
        targetContract(address(handler));
    }

    /// Depositors can always exit, fully, whatever happened before.
    function invariant_withdraw_always_succeeds() public {
        uint256 snap = vm.snapshotState();
        for (uint256 i; i < actors.length; ++i) {
            uint256 bal = hook.balanceOf(actors[i]);
            if (bal == 0) continue;
            vm.prank(actors[i]);
            hook.withdraw(bal, 0, 0, actors[i]);
            assertEq(hook.balanceOf(actors[i]), 0);
        }
        vm.revertToState(snap);
    }

    /// Hedge weights and capital allocations are always a probability distribution over active slots.
    function invariant_weights_and_allocs_sum_to_one() public view {
        uint256 sw;
        uint256 sa;
        for (uint256 i; i < hook.curatorCount(); ++i) {
            INoRegretHook.Curator memory c = hook.getCurator(i);
            if (!c.active) continue;
            sw += c.weight;
            sa += c.alloc;
        }
        assertEq(sw, 1e18, "weights");
        assertEq(sa, 1e18, "allocs");
        assertTrue(hook.getCurator(0).active, "benchmark never removed");
    }

    /// Curators never receive tokens (only performance-fee shares).
    function invariant_curators_hold_no_tokens() public view {
        for (uint256 i; i < curatorAddrs.length; ++i) {
            assertEq(token0.balanceOf(curatorAddrs[i]), 0);
            assertEq(token1.balanceOf(curatorAddrs[i]), 0);
        }
    }

    /// Internal accounting matches the PoolManager: every slice's liquidity is exactly its salted position,
    /// and the hook never holds loose ERC-20 (everything is a position or an ERC-6909 claim).
    function invariant_positions_reconcile() public view {
        PoolId pid = hook.poolId();
        for (uint256 i; i < hook.curatorCount(); ++i) {
            INoRegretHook.Curator memory c = hook.getCurator(i);
            (uint128 liq,,) = poolManager.getPositionInfo(pid, address(hook), c.tickLower, c.tickUpper, bytes32(i));
            assertEq(liq, c.liquidity, "slice liquidity == salted position");
        }
        assertEq(token0.balanceOf(address(hook)), 0);
        assertEq(token1.balanceOf(address(hook)), 0);
    }

    /// Shares are always backed, and the hook's NAV equals an independent recomputation: idle claims plus every
    /// slice's position amounts and uncollected fees, read straight from the PoolManager (via the Lens).
    function invariant_nav_matches_independent_recomputation() public view {
        if (hook.totalSupply() != 0) assertGt(hook.totalValue(), 0, "shares are backed");
        (uint160 p,) = oracle.latestSqrtPriceX96();
        (uint256 i0, uint256 i1) = hook.idleBalances();
        uint256 sum = SleeveMath.value(i0, i1, p);
        NoRegretLens.CuratorView[] memory v = lens.curators(hook);
        for (uint256 i; i < v.length; ++i) {
            sum += v[i].value;
        }
        assertApproxEqAbs(hook.totalValue(), sum, 16, "NAV bookkeeping");
    }

    /// Rolls keep working under random flow (the guard should essentially never trip with an arbitraged oracle).
    function invariant_rolls_succeed() public view {
        assertEq(handler.failedRolls(), 0, "a roll reverted");
    }
}
