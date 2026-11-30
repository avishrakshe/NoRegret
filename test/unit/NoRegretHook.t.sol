// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Vm} from "forge-std/Vm.sol";
import {ISignatureTransfer} from "permit2/src/interfaces/ISignatureTransfer.sol";

import {NoRegretHook} from "../../src/NoRegretHook.sol";
import {INoRegretHook} from "../../src/interfaces/INoRegretHook.sol";
import {MockOracle} from "../../src/oracle/MockOracle.sol";
import {NoRegretLens} from "../../src/periphery/NoRegretLens.sol";
import {NoRegretRouter} from "../../src/periphery/NoRegretRouter.sol";
import {NoRegretFixture} from "../utils/NoRegretFixture.sol";
import {EasyPosm} from "../utils/libraries/EasyPosm.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";

contract NoRegretHookTest is NoRegretFixture {
    using StateLibrary for *;
    using EasyPosm for IPositionManager;

    /*////////////////////////////// INIT //////////////////////////////*/

    function test_init_poolKeyAndBenchmark() public view {
        assertTrue(hook.initialized());
        assertEq(key.fee, LPFeeLibrary.DYNAMIC_FEE_FLAG);
        assertEq(address(key.hooks), address(hook));
        assertEq(hook.curatorCount(), 1);
        INoRegretHook.Curator memory b = _c(0);
        assertEq(b.owner, address(0));
        assertTrue(b.active);
        assertEq(b.tickLower, TickMath.minUsableTick(TICK_SPACING));
        assertEq(b.tickUpper, TickMath.maxUsableTick(TICK_SPACING));
        assertEq(b.weight, 1e18);
        assertEq(hook.curatedFee(), 3000);
        assertEq(hook.name(), "NoRegret LP");
        assertEq(hook.symbol(), "nrLP");
    }

    function test_init_revertsTwice() public {
        vm.expectRevert(INoRegretHook.AlreadyInitialized.selector);
        hook.initializePool(currency0, currency1, TICK_SPACING, SQRT_PRICE_1_1);
    }

    function test_init_onlyOwner() public {
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.NotOwner.selector);
        hook.initializePool(currency0, currency1, TICK_SPACING, SQRT_PRICE_1_1);
    }

    function test_foreignPoolCannotUseHook() public {
        PoolKey memory other = PoolKey(currency0, currency1, LPFeeLibrary.DYNAMIC_FEE_FLAG, 10, IHooks(address(hook)));
        vm.expectRevert(); // wrapped OnlyViaInitializePool
        poolManager.initialize(other, SQRT_PRICE_1_1);
    }

    function test_constructor_rejectsBadConfig() public {
        INoRegretHook.Config memory c = defaultConfig();
        c.floorWad = 0.7e18; // > cap
        vm.expectRevert(); // deployCodeTo wraps the constructor's InvalidConfig()
        this.deployWith(c);
    }

    function deployWith(INoRegretHook.Config memory c) external {
        _deployHook(oracle, c, address(HOOK_FLAGS ^ (uint160(0x5555) << 144)));
    }

    /*//////////////////////////// DEPOSIT /////////////////////////////*/

    function test_deposit_mintsSharesAndHoldsClaims() public {
        uint256 s = _deposit(alice, 10 ether, 10 ether);
        assertEq(hook.balanceOf(alice), s);
        (uint256 i0, uint256 i1) = hook.idleBalances();
        assertEq(i0, 10 ether);
        assertEq(i1, 10 ether);
        assertEq(token0.balanceOf(address(hook)), 0, "no loose ERC-20 in the hook");
        assertApproxEqAbs(hook.totalValue(), 20 ether, 1);
    }

    function test_deposit_secondDepositorPaysNav() public {
        uint256 s1 = _deposit(alice, 10 ether, 10 ether);
        uint256 s2 = _deposit(bob, 5 ether, 5 ether);
        assertApproxEqRel(s2 * 2, s1, 1e12);
    }

    function test_deposit_singleSidedPricedAtOracle() public {
        oracle.setTick(0);
        uint256 s1 = _deposit(alice, 10 ether, 0);
        uint256 s2 = _deposit(bob, 0, 10 ether);
        assertApproxEqRel(s1, s2, 1e12);
    }

    function test_deposit_revertsFirstTooSmall() public {
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.FirstDepositTooSmall.selector);
        hook.deposit(1e10, 1e10, 0, alice);
    }

    function test_deposit_revertsZeroShares() public {
        _deposit(alice, 10 ether, 10 ether);
        vm.prank(bob);
        vm.expectRevert(INoRegretHook.ZeroShares.selector);
        hook.deposit(0, 0, 0, bob);
    }

    function test_deposit_slippage() public {
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.Slippage.selector);
        hook.deposit(10 ether, 10 ether, type(uint256).max, alice);
    }

    function test_deposit_paused() public {
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.NotOwner.selector);
        hook.setDepositsPaused(true);
        hook.setDepositsPaused(true);
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.DepositsArePaused.selector);
        hook.deposit(10 ether, 10 ether, 0, alice);
    }

    function test_deposit_revertsStaleOracle() public {
        vm.warp(block.timestamp + 4 days);
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.StaleOracle.selector);
        hook.deposit(10 ether, 10 ether, 0, alice);
    }

    function test_deposit_revertsWhenSpotFarFromOracle() public {
        oracle.setTick(1000);
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.SpotDeviatesFromOracle.selector);
        hook.deposit(10 ether, 10 ether, 0, alice);
    }

    function test_depositWithPermit2_viaRouter() public {
        NoRegretRouter router = new NoRegretRouter(ISignatureTransfer(address(permit2)), hook);
        (address signer, uint256 pk) = makeAddrAndKey("permitSigner");
        token0.mint(signer, 10 ether);
        token1.mint(signer, 10 ether);
        vm.startPrank(signer);
        token0.approve(address(permit2), type(uint256).max);
        token1.approve(address(permit2), type(uint256).max);
        vm.stopPrank();

        ISignatureTransfer.TokenPermissions[] memory perms = new ISignatureTransfer.TokenPermissions[](2);
        perms[0] = ISignatureTransfer.TokenPermissions(address(token0), 10 ether);
        perms[1] = ISignatureTransfer.TokenPermissions(address(token1), 10 ether);
        ISignatureTransfer.PermitBatchTransferFrom memory permit =
            ISignatureTransfer.PermitBatchTransferFrom(perms, 0, block.timestamp + 1 hours);
        bytes memory sig = _signBatch(permit, pk, address(router));

        vm.prank(signer);
        uint256 shares = router.depositWithPermit2(permit, sig, 0, signer);
        assertGt(shares, 0);
        assertEq(hook.balanceOf(signer), shares);
        assertEq(token0.balanceOf(address(router)), 0);
    }

    function test_router_rejectsWrongTokens() public {
        NoRegretRouter router = new NoRegretRouter(ISignatureTransfer(address(permit2)), hook);
        ISignatureTransfer.TokenPermissions[] memory perms = new ISignatureTransfer.TokenPermissions[](2);
        perms[0] = ISignatureTransfer.TokenPermissions(address(token1), 1);
        perms[1] = ISignatureTransfer.TokenPermissions(address(token0), 1);
        vm.expectRevert(INoRegretHook.InvalidPermit2Batch.selector);
        router.depositWithPermit2(ISignatureTransfer.PermitBatchTransferFrom(perms, 0, block.timestamp), "", 0, alice);
    }

    function _signBatch(ISignatureTransfer.PermitBatchTransferFrom memory permit, uint256 pk, address spender)
        internal
        view
        returns (bytes memory)
    {
        bytes32 tpHash = keccak256("TokenPermissions(address token,uint256 amount)");
        bytes32[] memory tp = new bytes32[](permit.permitted.length);
        for (uint256 i; i < tp.length; ++i) {
            tp[i] = keccak256(abi.encode(tpHash, permit.permitted[i]));
        }
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "PermitBatchTransferFrom(TokenPermissions[] permitted,address spender,uint256 nonce,uint256 deadline)TokenPermissions(address token,uint256 amount)"
                ),
                keccak256(abi.encodePacked(tp)),
                spender,
                permit.nonce,
                permit.deadline
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", permit2.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    /*//////////////////////////// CURATORS ////////////////////////////*/

    function test_register_storesProposal() public {
        uint256 id = _register(curatorA, -600, 600, 500);
        assertEq(id, 1);
        INoRegretHook.Curator memory c = _c(1);
        assertEq(c.owner, curatorA);
        assertEq(c.tickLower, -600);
        assertEq(c.tickUpper, 600);
        assertEq(c.feeVote, 500);
        assertTrue(c.active);
    }

    function test_register_takesBond() public {
        INoRegretHook.Config memory cfg = defaultConfig();
        cfg.minBondShares = 1e18;
        NoRegretHook h2 = _deployHook(oracle, cfg, address(HOOK_FLAGS ^ (uint160(0x6666) << 144)));
        h2.initializePool(currency0, currency1, 10, SQRT_PRICE_1_1);
        vm.startPrank(curatorA);
        token0.approve(address(h2), type(uint256).max);
        token1.approve(address(h2), type(uint256).max);
        h2.deposit(1 ether, 1 ether, 0, curatorA);
        vm.expectRevert(INoRegretHook.BondTooSmall.selector);
        h2.registerCurator(1e17, "", -600, 600, 500);
        uint256 before = h2.balanceOf(curatorA);
        h2.registerCurator(1e18, "", -600, 600, 500);
        vm.stopPrank();
        assertEq(h2.balanceOf(curatorA), before - 1e18);
        assertEq(h2.balanceOf(address(h2)), 1e18);
    }

    function test_register_mandateChecks() public {
        vm.startPrank(curatorA);
        vm.expectRevert(INoRegretHook.InvalidRange.selector);
        hook.registerCurator(0, "", -610, 600, 500); // misaligned
        vm.expectRevert(INoRegretHook.InvalidRange.selector);
        hook.registerCurator(0, "", 600, -600, 500); // inverted
        vm.expectRevert(INoRegretHook.RangeTooNarrow.selector);
        hook.registerCurator(0, "", -60, 0, 500);
        vm.expectRevert(INoRegretHook.RangeOffCenter.selector);
        hook.registerCurator(0, "", 6000, 7200, 500);
        vm.expectRevert(INoRegretHook.FeeVoteOutOfBounds.selector);
        hook.registerCurator(0, "", -600, 600, 50_000);
        vm.stopPrank();
    }

    function test_register_maxCurators() public {
        for (uint256 i = 1; i < 8; ++i) {
            _register(address(uint160(1000 + i)), -600, 600, 500);
        }
        vm.expectRevert(INoRegretHook.TooManyCurators.selector);
        _register(curatorA, -600, 600, 500);
    }

    function test_propose_onlyOwnerCooldownBenchmark() public {
        uint256 id = _register(curatorA, -600, 600, 500);
        vm.prank(curatorB);
        vm.expectRevert(INoRegretHook.NotCurator.selector);
        hook.proposeRange(id, -1200, 1200, 500);
        vm.prank(curatorA);
        vm.expectRevert(INoRegretHook.ProposalCooldown.selector);
        hook.proposeRange(id, -1200, 1200, 500);
        vm.expectRevert(INoRegretHook.BenchmarkImmutable.selector);
        hook.proposeRange(0, -1200, 1200, 500);
        vm.warp(block.timestamp + 1 hours);
        _syncOracle();
        vm.prank(curatorA);
        hook.proposeRange(id, -1200, 1200, 800);
        INoRegretHook.Curator memory c = _c(id);
        assertEq(c.tickLower, -600, "takes effect at next roll");
        assertEq(c.nextTickLower, -1200);
        assertEq(c.feeVote, 800);
    }

    function test_propose_appliesAtRoll() public {
        _deposit(alice, 100 ether, 100 ether);
        uint256 id = _register(curatorA, -600, 600, 500);
        _roll();
        vm.warp(block.timestamp + 1 hours);
        _syncOracle();
        vm.prank(curatorA);
        hook.proposeRange(id, -1800, 1800, 500);
        _warpEpoch();
        _roll();
        INoRegretHook.Curator memory c = _c(id);
        assertEq(c.tickLower, -1800);
        assertEq(c.tickUpper, 1800);
        (uint128 liq,,) = poolManager.getPositionInfo(poolId, address(hook), -1800, 1800, bytes32(id));
        assertEq(liq, c.liquidity, "position lives at the new range under the curator's salt");
        (uint128 old,,) = poolManager.getPositionInfo(poolId, address(hook), -600, 600, bytes32(id));
        assertEq(old, 0);
    }

    function test_retire_returnsBondAndStopsDeploying() public {
        _deposit(alice, 100 ether, 100 ether);
        uint256 id = _register(curatorA, -600, 600, 500);
        _roll();
        assertGt(_c(id).liquidity, 0);
        vm.prank(curatorA);
        hook.retire(id);
        vm.prank(curatorA);
        vm.expectRevert(INoRegretHook.CuratorInactive.selector);
        hook.retire(id);
        _warpEpoch();
        _roll();
        INoRegretHook.Curator memory c = _c(id);
        assertFalse(c.active);
        assertEq(c.liquidity, 0);
        assertEq(c.alloc, 0);
        assertEq(_c(0).alloc, 1e18);
    }

    /*////////////////////////////// ROLL //////////////////////////////*/

    function test_roll_firstRollDeploysEverything() public {
        _deposit(alice, 100 ether, 100 ether);
        _roll();
        assertEq(hook.epoch(), 1);
        assertGt(_c(0).liquidity, 0);
        (uint256 i0, uint256 i1) = hook.idleBalances();
        assertLt(i0 + i1, 1e12, "symmetric inventory deploys almost fully");
        assertApproxEqRel(hook.totalValue(), 200 ether, 1e12);
    }

    function test_roll_revertsBeforeEpochEnd() public {
        _deposit(alice, 100 ether, 100 ether);
        _roll();
        vm.expectRevert(INoRegretHook.EpochNotOver.selector);
        hook.rollEpoch();
        assertEq(hook.timeUntilRoll(), 1 days);
    }

    function test_roll_weightsAndAllocsSumToOne_floorApplied() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _register(curatorB, -3000, 3000, 10_000);
        _roll();
        uint256 sw;
        uint256 sa;
        for (uint256 i; i < 3; ++i) {
            sw += _c(i).weight;
            sa += _c(i).alloc;
        }
        assertEq(sw, 1e18);
        assertEq(sa, 1e18);
        assertGe(_c(1).alloc, 0.05e18);
        assertGe(_c(2).alloc, 0.05e18);
    }

    function test_roll_curatedFeeIsCapitalWeightedMedian() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _register(curatorB, -3000, 3000, 10_000);
        _roll();
        // benchmark holds the majority of capital -> its 3000 vote is the median
        assertEq(hook.curatedFee(), 3000);
    }

    function test_beforeSwap_appliesCuratedFee() public {
        _deposit(alice, 100 ether, 100 ether);
        _roll();
        vm.recordLogs();
        _swap(true, 1 ether);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)");
        bool found;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == sig) {
                (,,,,, uint24 fee) = abi.decode(logs[i].data, (int128, int128, uint160, uint128, int24, uint24));
                assertEq(fee, hook.curatedFee());
                found = true;
            }
        }
        assertTrue(found);
    }

    function test_beforeSwap_onlyPoolManager() public {
        vm.expectRevert();
        hook.beforeSwap(address(this), key, SwapParams(true, -1, 0), "");
    }

    function test_roll_scoresAndRewardsKeeper() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        uint256 wBefore = _c(1).weight;
        for (uint256 i; i < 20; ++i) {
            _swap(i % 2 == 0, 2 ether);
        }
        _warpEpoch();
        uint256 k0 = token0.balanceOf(keeper);
        uint256 k1 = token1.balanceOf(keeper);
        _roll();
        assertGt(token0.balanceOf(keeper) + token1.balanceOf(keeper), k0 + k1, "keeper paid in kind");
        assertGt(_c(1).lastScore, 0, "narrow in-range curator earned fees, beat hodl");
        assertGt(_c(1).lastScore, _c(0).lastScore, "concentration earns more fees per unit capital");
        assertGt(_c(1).weight, wBefore, "Hedge moved weight toward the winner");
    }

    function test_roll_performanceFeeMintsSharesToCurator() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        for (uint256 i; i < 20; ++i) {
            _swap(i % 2 == 0, 2 ether);
        }
        _warpEpoch();
        _roll();
        assertGt(hook.balanceOf(curatorA), 0, "curator paid in shares only");
        assertEq(token0.balanceOf(curatorA), 1_000_000 ether, "curator never receives tokens");
        assertGt(_c(1).highWaterMark, 1e18);
    }

    function test_roll_noPerfFeeBelowHighWaterMark() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        // a large one-way move: impermanent loss of the narrow range dwarfs the fees of that one swap
        _swap(false, 60 ether);
        _syncOracle();
        assertGt(_spotTick(), 500);
        _warpEpoch();
        _roll();
        assertLt(_c(1).lastScore, 0, "narrow range lost vs hodl");
        assertEq(hook.balanceOf(curatorA), 0, "no performance fee below the high-water mark");
        assertEq(_c(1).highWaterMark, 1e18);
    }

    /// The roll rebalances a lopsided inventory with a bounded self-swap against the rest of the pool.
    function test_roll_rebalancesInventoryAgainstExternalLiquidity() public {
        // third-party liquidity around the price (the "rest of the market")
        positionManager.mint(
            key, -3000, 3000, 20_000 ether, type(uint128).max, type(uint128).max, address(this), block.timestamp, ""
        );
        _deposit(alice, 0, 100 ether); // token1 only: the full-range benchmark needs both tokens
        _roll();
        (uint256 i0, uint256 i1) = hook.idleBalances();
        uint256 idleValue = i0 * 1 + i1; // price ~1
        assertLt(idleValue, hook.totalValue() / 10, "most of the one-sided deposit was deployed after the swap");
        assertGt(_c(0).liquidity, 0);
        assertLe(_spotTick() < 0 ? -_spotTick() : _spotTick(), 50, "swap stayed within maxRollDeviationTicks/2");
    }

    function test_roll_withoutExternalLiquidity_keepsExcessIdle() public {
        _deposit(alice, 0, 100 ether);
        _roll(); // nothing to trade against -> no swap; the excess token waits as claims
        (uint256 i0, uint256 i1) = hook.idleBalances();
        assertEq(i0, 0);
        assertApproxEqAbs(i1, 100 ether, 1e12);
    }

    /*//////////////////////////// WITHDRAW ////////////////////////////*/

    function test_withdraw_inKindProRata() public {
        _deposit(alice, 100 ether, 100 ether);
        _deposit(bob, 50 ether, 50 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        uint256 sb = hook.balanceOf(bob);
        NoRegretLens lens = new NoRegretLens();
        (uint256 p0, uint256 p1) = lens.previewWithdraw(hook, sb);
        (uint256 b0, uint256 b1) = _withdrawAll(bob);
        assertApproxEqRel(b0, p0, 1e12, "preview matches");
        assertApproxEqRel(b1, p1, 1e12, "preview matches");
        assertApproxEqRel(b0 + b1, 100 ether, 1e15);
        assertEq(hook.balanceOf(bob), 0);
    }

    function test_withdraw_slippage() public {
        _deposit(alice, 10 ether, 10 ether);
        uint256 s = hook.balanceOf(alice);
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.Slippage.selector);
        hook.withdraw(s, 100 ether, 0, alice);
        vm.prank(alice);
        vm.expectRevert(INoRegretHook.ZeroShares.selector);
        hook.withdraw(0, 0, 0, alice);
    }

    function test_withdraw_partialKeepsScoreConsistent() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        for (uint256 i; i < 10; ++i) {
            _swap(i % 2 == 0, 2 ether);
        }
        uint256 half = hook.balanceOf(alice) / 2;
        vm.prank(alice);
        hook.withdraw(half, 0, 0, alice);
        for (uint256 i; i < 10; ++i) {
            _swap(i % 2 == 0, 2 ether);
        }
        _warpEpoch();
        _roll();
        // score stays a sane per-capital number despite the mid-epoch withdrawal
        assertGt(_c(1).lastScore, 0);
        assertLt(_c(1).lastScore, 0.05e18);
    }

    function test_lens_curatorsAndPreviewDeposit() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
        NoRegretLens lens = new NoRegretLens();
        NoRegretLens.CuratorView[] memory v = lens.curators(hook);
        assertEq(v.length, 2);
        assertApproxEqRel(v[0].value + v[1].value, hook.totalValue(), 1e12);
        assertApproxEqRel(lens.previewDeposit(hook, 1 ether, 1 ether), _deposit(bob, 1 ether, 1 ether), 1e12);
        (uint160 p, int24 t,) = lens.spot(hook);
        assertEq(p, _spot());
        assertEq(t, _spotTick());
    }

    function test_mockOracle_access() public {
        vm.prank(alice);
        vm.expectRevert(MockOracle.NotPusher.selector);
        oracle.setTick(5);
        vm.prank(alice);
        vm.expectRevert(MockOracle.NotOwner.selector);
        oracle.setPusher(alice, true);
        oracle.setPusher(alice, true);
        vm.prank(alice);
        oracle.setTick(5);
        vm.expectRevert(MockOracle.InvalidPrice.selector);
        oracle.setSqrtPriceX96(1);
        oracle.transferOwnership(bob);
        assertEq(oracle.owner(), bob);
    }
}
