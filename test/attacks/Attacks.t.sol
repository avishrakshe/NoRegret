// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {ERC20} from "solady/tokens/ERC20.sol";
import {ReentrancyGuardTransient} from "solady/utils/ReentrancyGuardTransient.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {NoRegretHook} from "../../src/NoRegretHook.sol";
import {INoRegretHook} from "../../src/interfaces/INoRegretHook.sol";
import {SleeveMath} from "../../src/libraries/SleeveMath.sol";
import {NoRegretFixture} from "../utils/NoRegretFixture.sol";

/// @dev Mints ERC-6909 claims directly to a target (a "donation" that inflates the vault's idle buffer).
contract ClaimDonor is IUnlockCallback {
    IPoolManager immutable pm;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function donate(Currency c, address to, uint256 amount) external {
        pm.unlock(abi.encode(c, to, amount));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (Currency c, address to, uint256 amount) = abi.decode(data, (Currency, address, uint256));
        pm.sync(c);
        MockERC20(Currency.unwrap(c)).transfer(address(pm), amount);
        pm.settle();
        pm.mint(to, c.toId(), amount);
        return "";
    }
}

/// @dev ERC-20 that re-enters the hook from inside transferFrom.
contract ReentrantToken is MockERC20 {
    NoRegretHook public target;
    bool public armed;
    bytes public innerError;

    constructor() MockERC20("Reentrant", "RE", 18) {}

    function arm(NoRegretHook t) external {
        target = t;
        armed = true;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (armed) {
            armed = false;
            try target.deposit(1, 1, 0, from) {} // must hit the reentrancy guard
                catch (bytes memory err) {
                innerError = err;
            }
        }
        return super.transferFrom(from, to, amount);
    }
}

contract AttacksTest is NoRegretFixture {
    function _seed() internal {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -600, 600, 500);
        _roll();
    }

    /// Threat: a curator (or anyone) pushes spot right before the roll to distort scores / redeployment.
    function test_roll_reverts_when_spot_manipulated() public {
        _seed();
        _swap(true, 40 ether); // dump token0: spot moves far below the oracle
        assertLt(_spotTick(), -100);
        vm.warp(block.timestamp + 1 days);
        oracle.setSqrtPriceX96(SQRT_PRICE_1_1); // honest, fresh oracle
        vm.expectRevert(INoRegretHook.SpotDeviatesFromOracle.selector);
        hook.rollEpoch();
        // deposits are guarded the same way (no buying shares against a manipulated pool)
        vm.prank(bob);
        vm.expectRevert(INoRegretHook.SpotDeviatesFromOracle.selector);
        hook.deposit(1 ether, 1 ether, 0, bob);
    }

    /// Threat: scoring uses the oracle, so pumping spot (within the guard) cannot inflate a score.
    function test_score_ignores_spot_within_guard() public {
        _seed();
        vm.warp(block.timestamp + 1 days);
        oracle.setSqrtPriceX96(SQRT_PRICE_1_1);
        _swap(false, 4 ether); // nudge spot up, still inside maxRollDeviationTicks
        int24 t = _spotTick();
        assertGt(t, 0);
        assertLe(t, 100);
        _roll();
        // only fees from the nudge count; valuation uses P_end = oracle = P_start
        INoRegretHook.Curator memory c = _c(1);
        assertLt(c.lastScore, 0.01e18);
    }

    /// Threat: a curator tries to move funds. There is no function for it; the only power is proposeRange.
    function test_curator_cannot_withdraw_or_transfer() public {
        _seed();
        uint256 t0 = token0.balanceOf(curatorA);
        uint256 t1 = token1.balanceOf(curatorA);
        vm.startPrank(curatorA);
        vm.expectRevert(ERC20.InsufficientBalance.selector);
        hook.withdraw(1, 0, 0, curatorA);
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.unlockCallback(abi.encode(INoRegretHook.Action.WITHDRAW, abi.encode(1e18, 1e18, curatorA)));
        vm.expectRevert(ERC20.InsufficientAllowance.selector);
        hook.transferFrom(alice, curatorA, 1);
        vm.stopPrank();
        for (uint256 i; i < 6; ++i) {
            _swap(i % 2 == 0, 2 ether);
        }
        _warpEpoch();
        _roll();
        assertEq(token0.balanceOf(curatorA), t0, "curator received no token0");
        assertEq(token1.balanceOf(curatorA), t1, "curator received no token1");
    }

    /// Threat: hostile curators + a dead oracle try to trap depositors. Withdraw needs no price and still works.
    function test_withdraw_works_with_hostile_curators_and_dead_oracle() public {
        _seed();
        _register(curatorB, 0, 1080, 30_000); // valid but one-sided range, max fee vote
        vm.warp(block.timestamp + 1 hours);
        _syncOracle();
        vm.prank(curatorA);
        hook.proposeRange(1, 480, 600, 30_000);
        _warpEpoch();
        _roll();
        vm.warp(block.timestamp + 30 days); // oracle now stale: deposits and rolls are frozen...
        vm.expectRevert(INoRegretHook.StaleOracle.selector);
        hook.rollEpoch();
        (uint256 a0, uint256 a1) = _withdrawAll(alice); // ...but exits are not
        assertApproxEqRel(a0 + a1, 200 ether, 0.01e18);
        assertEq(hook.balanceOf(alice), 0);
    }

    /// Threat: a curator wash-trades through its own narrow range to farm fees / performance fees.
    /// The attacker pays the full swap fee on every trade, its slice only earns part of it, and the curator only
    /// receives perfFeeBps of the excess, so the attack loses money.
    function test_wash_trading_costs_attacker_more_than_gain() public {
        _deposit(alice, 100 ether, 100 ether);
        _register(curatorA, -60, 60, 30_000); // narrowest range, max fee vote
        _roll();
        uint256 before0 = token0.balanceOf(curatorA);
        uint256 before1 = token1.balanceOf(curatorA);
        vm.startPrank(curatorA);
        token0.approve(address(swapRouter), type(uint256).max);
        token1.approve(address(swapRouter), type(uint256).max);
        for (uint256 i; i < 30; ++i) {
            swapRouter.swapExactTokensForTokens(1 ether, 0, i % 2 == 0, key, "", curatorA, block.timestamp + 1);
        }
        vm.stopPrank();
        _warpEpoch();
        _roll();
        uint160 p = _spot();
        uint256 spent = SleeveMath.value(before0, before1, p)
            - SleeveMath.value(token0.balanceOf(curatorA), token1.balanceOf(curatorA), p);
        uint256 shareValue = hook.balanceOf(curatorA) * hook.totalValue() / hook.totalSupply();
        emit log_named_uint("attacker spent (token1 units)", spent);
        emit log_named_uint("perf-fee shares worth", shareValue);
        assertGt(spent, shareValue * 5, "wash trading is strongly unprofitable");
    }

    /// Threat: sybil curators flood the registry. Each gets only the trial floor, the cap protects the rest,
    /// and the registry is bounded (8 slots).
    function test_sybil_bounded_by_floor_and_cap() public {
        _deposit(alice, 100 ether, 100 ether);
        for (uint256 i = 1; i < 8; ++i) {
            _register(address(uint160(0xBAD0 + i)), -600, 600, 500);
        }
        vm.expectRevert(INoRegretHook.TooManyCurators.selector);
        _register(curatorA, -600, 600, 500);
        _roll();
        uint256 sybilTotal;
        for (uint256 i = 1; i < 8; ++i) {
            uint256 a = _c(i).alloc;
            assertLe(a, 0.0572e18, "each sybil near its trial floor");
            sybilTotal += a;
        }
        assertLe(_c(0).alloc, 0.6e18, "cap");
        assertApproxEqAbs(sybilTotal + _c(0).alloc, 1e18, 10);
        // sybils with no edge never grow: after epochs of zero-fee trading their weight stays at the minimum
        for (uint256 e; e < 3; ++e) {
            _warpEpoch();
            _roll();
        }
        for (uint256 i = 1; i < 8; ++i) {
            assertLe(_c(i).alloc, 0.0572e18);
        }
    }

    /// Threat: first-depositor share-inflation via a donation to the vault.
    function test_first_depositor_inflation() public {
        // attacker makes the smallest allowed first deposit
        vm.prank(bob);
        hook.deposit(5e14, 5e14, 0, bob);
        // plain ERC-20 transfers to the hook are not counted in NAV at all
        token0.mint(address(this), 100 ether);
        token0.transfer(address(hook), 50 ether);
        // ERC-6909 claim donation IS counted (it is real value) -> the expensive version of the attack
        ClaimDonor donor = new ClaimDonor(poolManager);
        token0.mint(address(donor), 50 ether);
        donor.donate(currency0, address(hook), 50 ether);

        uint256 navBefore = hook.totalValue();
        uint256 s = _deposit(alice, 10 ether, 10 ether);
        assertGt(s, 0, "victim gets shares");
        uint256 victimValue = s * hook.totalValue() / hook.totalSupply();
        assertGe(victimValue, 20 ether * 999 / 1000, "victim loses < 0.1% to rounding");
        // the 50 ether ERC-20 transfer is simply lost; the claim donation is at best recovered
        uint256 attackerValue = hook.balanceOf(bob) * hook.totalValue() / hook.totalSupply();
        assertLe(attackerValue, 50 ether + 1e15, "attacker cannot profit: at best recovers the claims it donated");
        assertLt(attackerValue, navBefore + 1);
    }

    /// Threat: reentrancy via a malicious token during deposit.
    function test_reentrancy_blocked() public {
        ReentrantToken re = new ReentrantToken();
        MockERC20 other = new MockERC20("O", "O", 18);
        (Currency c0, Currency c1) = address(re) < address(other)
            ? (Currency.wrap(address(re)), Currency.wrap(address(other)))
            : (Currency.wrap(address(other)), Currency.wrap(address(re)));
        NoRegretHook h2 = _deployHook(oracle, defaultConfig(), address(HOOK_FLAGS ^ (uint160(0x7777) << 144)));
        h2.initializePool(c0, c1, TICK_SPACING, SQRT_PRICE_1_1);
        re.mint(alice, 10 ether);
        other.mint(alice, 10 ether);
        vm.startPrank(alice);
        re.approve(address(h2), type(uint256).max);
        other.approve(address(h2), type(uint256).max);
        vm.stopPrank();
        re.arm(h2);
        vm.prank(alice);
        h2.deposit(1 ether, 1 ether, 0, alice);
        assertEq(bytes4(re.innerError()), ReentrancyGuardTransient.Reentrancy.selector, "re-entry was rejected");
        assertEq(h2.balanceOf(alice), h2.totalSupply(), "only the outer deposit minted");
    }

    /// Threat: callbacks invoked by anyone but the PoolManager.
    function test_callbacks_onlyPoolManager() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.unlockCallback(abi.encode(INoRegretHook.Action.ROLL, abi.encode(address(this))));
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeInitialize(address(this), key, SQRT_PRICE_1_1);
    }

    /// Rounding: an immediate deposit+withdraw never returns more value than was put in.
    function testFuzz_depositWithdraw_neverProfits(uint96 a0, uint96 a1, uint8 swaps) public {
        _seed();
        for (uint256 i; i < swaps % 8; ++i) {
            _swap(i % 2 == 0, 1 ether);
        }
        a0 = uint96(bound(a0, 1e12, 500 ether));
        a1 = uint96(bound(a1, 1e12, 500 ether));
        _syncOracle();
        uint160 p = _spot();
        uint256 inValue = SleeveMath.value(a0, a1, p);
        uint256 s = _deposit(bob, a0, a1);
        vm.prank(bob);
        (uint256 o0, uint256 o1) = hook.withdraw(s, 0, 0, bob);
        assertLe(SleeveMath.value(o0, o1, p), inValue + 2, "no free value from rounding");
    }
}
