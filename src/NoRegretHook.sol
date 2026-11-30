// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {ERC20} from "solady/tokens/ERC20.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";
import {ReentrancyGuardTransient} from "solady/utils/ReentrancyGuardTransient.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

import {INoRegretHook} from "./interfaces/INoRegretHook.sol";
import {IPriceOracle} from "./interfaces/IPriceOracle.sol";
import {CuratedFee} from "./libraries/CuratedFee.sol";
import {Hedge} from "./libraries/Hedge.sol";
import {SleeveMath} from "./libraries/SleeveMath.sol";
import {SliceLib} from "./libraries/SliceLib.sol";

/// @title NoRegretHook — the pool that learns who should manage it
/// @author Avish Rakshe (@avishrakshe)
/// @notice A Uniswap v4 hook that is also an ERC-20 vault (`nrLP`). Depositors' liquidity is split into slices, one
///         per curator; every slice is a real position in the SAME pool owned by this hook, keyed by
///         `salt = bytes32(curatorId)`. Each epoch every slice is scored against simply holding its tokens, valued
///         at an external oracle price, and capital is re-allocated with the Hedge (exponential weights) rule,
///         which has a provable regret bound against the best curator in hindsight.
/// @dev Curators can only submit ranges and fee votes; no function lets them move funds. Withdrawals are in-kind,
///      pro-rata, need no price, and cannot be paused. Slot 0 is a passive full-range benchmark that nobody owns.
///      Position operations live in the external library {SliceLib} (delegatecalled, so they act as the hook).
contract NoRegretHook is BaseHook, IUnlockCallback, ERC20, ReentrancyGuardTransient, INoRegretHook {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using SafeTransferLib for address;
    using FixedPointMathLib for uint256;

    /*//////////////////////////////////////////////////////////////
                                CONSTANTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Maximum number of curator slots including the benchmark.
    uint256 public constant MAX_CURATORS = 8;
    uint256 internal constant WAD = 1e18;
    /// @dev ERC-4626-style virtual offset: an inflation attack must donate ~1e3x the victim's deposit.
    uint256 internal constant VIRTUAL_SHARES = 1e3;
    uint256 internal constant VIRTUAL_ASSETS = 1;
    /// @dev Relative haircut on deployable inventory so add-liquidity round-ups can never overdraw (1e-9).
    uint256 internal constant DEPLOY_HAIRCUT = 1e9;

    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Price source for every valuation (never the pool's spot price).
    IPriceOracle public immutable oracle;
    /// @notice Deployer; may only initialise the pool once and pause DEPOSITS (never withdrawals).
    address public immutable owner;

    Config internal _config;
    PoolKey internal _poolKey;
    /// @notice The single pool this hook serves.
    PoolId public poolId;
    bool public initialized;
    bool public depositsPaused;
    /// @notice Current curated LP fee (pips) returned from `beforeSwap` with the override flag.
    uint24 public curatedFee;
    /// @notice Number of completed rolls.
    uint32 public epoch;
    /// @notice Timestamp of the last roll (or pool initialisation).
    uint64 public epochStart;
    /// @notice Oracle sqrtPrice at the last roll; the "start price" for this epoch's scores.
    uint160 public epochStartSqrtPrice;
    /// @notice Number of registered curator slots (including the benchmark and retired ones).
    uint256 public curatorCount;
    Curator[MAX_CURATORS] internal _curators;

    /// @dev Scratch space for one roll, kept in memory to avoid stack-too-deep.
    struct RollCtx {
        uint160 sqrtOracle;
        uint160 sqrtSpot;
        int24 spotTick;
        uint256 n;
        uint256 nextEpoch;
        uint256 idle0; // ERC-6909 claims before the roll
        uint256 idle1;
        uint256 avail0; // liquid inventory during the roll (idle + removed + fees − keeper reward − re-added)
        uint256 avail1;
        uint256 fresh0; // fees collected at this roll (keeper reward base)
        uint256 fresh1;
        uint256 nav;
        bool[] active;
        SliceLib.Harvest[] h;
    }

    /*//////////////////////////////////////////////////////////////
                               CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param _manager The v4 PoolManager.
    /// @param _oracle Price oracle (token1 per token0).
    /// @param cfg Immutable strategy and safety parameters.
    constructor(IPoolManager _manager, IPriceOracle _oracle, Config memory cfg) BaseHook(_manager) {
        if (
            cfg.epochLength == 0 || cfg.maxOracleAge == 0 || cfg.minWidthTicks <= 0 || cfg.maxCenterDeviationTicks <= 0
                || cfg.maxRollDeviationTicks <= 0 || cfg.maxDepositDeviationTicks <= 0 || cfg.minFee > cfg.defaultFee
                || cfg.defaultFee > cfg.maxFee || cfg.maxFee > LPFeeLibrary.MAX_LP_FEE || cfg.perfFeeBps > 3000
                || cfg.keeperFeeBps > 500 || cfg.capWad > WAD || cfg.floorWad > cfg.capWad || cfg.capWad == 0
                || uint256(cfg.etaWad) * cfg.clipWad > 20 * WAD * WAD || cfg.minWeightWad > WAD / MAX_CURATORS
        ) revert InvalidConfig();
        oracle = _oracle;
        owner = msg.sender;
        _config = cfg;
    }

    /*//////////////////////////////////////////////////////////////
                             HOOK CALLBACKS
    //////////////////////////////////////////////////////////////*/

    /// @notice Only `beforeInitialize` (to forbid foreign pools) and `beforeSwap` (curated fee) are used.
    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeSwap = true;
    }

    /// @dev v4 skips hook callbacks when the hook itself calls `initialize` (Hooks.noSelfCall), so this only runs
    ///      for third parties: no pool other than the one created by `initializePool` can ever use this hook.
    function _beforeInitialize(address, PoolKey calldata, uint160) internal pure override returns (bytes4) {
        revert OnlyViaInitializePool();
    }

    /// @dev One SLOAD: the fee curators voted for, as an override of the dynamic-fee pool's LP fee.
    function _beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        return (
            IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, curatedFee | LPFeeLibrary.OVERRIDE_FEE_FLAG
        );
    }

    /*//////////////////////////////////////////////////////////////
                                  ADMIN
    //////////////////////////////////////////////////////////////*/

    /// @notice Creates the pool (dynamic-fee flag) and the passive full-range benchmark slot. Callable once.
    /// @param currency0 Lower-sorted ERC-20 (native ETH is not supported).
    /// @param currency1 Higher-sorted ERC-20.
    /// @param tickSpacing Pool tick spacing.
    /// @param sqrtPriceX96 Initial price.
    function initializePool(Currency currency0, Currency currency1, int24 tickSpacing, uint160 sqrtPriceX96)
        external
        returns (PoolId id)
    {
        if (msg.sender != owner) revert NotOwner();
        if (initialized) revert AlreadyInitialized();
        if (currency0.isAddressZero()) revert InvalidConfig();
        PoolKey memory key = PoolKey(currency0, currency1, LPFeeLibrary.DYNAMIC_FEE_FLAG, tickSpacing, IHooks(this));
        initialized = true;
        _poolKey = key;
        id = key.toId();
        poolId = id;
        curatedFee = _config.defaultFee;
        epochStart = uint64(block.timestamp);

        Curator storage b = _curators[0];
        b.active = true;
        b.feeVote = _config.defaultFee;
        b.tickLower = TickMath.minUsableTick(tickSpacing);
        b.tickUpper = TickMath.maxUsableTick(tickSpacing);
        b.weight = WAD;
        b.alloc = WAD;
        b.excessIndex = WAD;
        b.highWaterMark = WAD;
        curatorCount = 1;

        poolManager.initialize(key, sqrtPriceX96);
        emit PoolInitialized(id, sqrtPriceX96, tickSpacing);
        emit CuratorRegistered(0, address(0), 0, "benchmark:passive-full-range");
    }

    /// @notice Pauses or resumes deposits. Withdrawals can never be paused.
    function setDepositsPaused(bool paused) external {
        if (msg.sender != owner) revert NotOwner();
        depositsPaused = paused;
        emit DepositsPaused(paused);
    }

    /*//////////////////////////////////////////////////////////////
                                CURATORS
    //////////////////////////////////////////////////////////////*/

    /// @notice Registers a curator with an initial range. The bond (vault shares) is locked until retirement.
    /// @dev The curator starts at the minimum weight and receives the trial-slice floor at the next roll.
    /// @return id The new curator slot.
    function registerCurator(
        uint128 bondShares,
        string calldata metadataURI,
        int24 tickLower,
        int24 tickUpper,
        uint24 feeVote
    ) external nonReentrant returns (uint256 id) {
        if (!initialized) revert NotInitialized();
        id = curatorCount;
        if (id >= MAX_CURATORS) revert TooManyCurators();
        if (bondShares < _config.minBondShares) revert BondTooSmall();
        _validateProposal(tickLower, tickUpper, feeVote);

        curatorCount = id + 1;
        Curator storage c = _curators[id];
        c.owner = msg.sender;
        c.active = true;
        c.bondShares = bondShares;
        c.feeVote = feeVote;
        c.tickLower = tickLower;
        c.tickUpper = tickUpper;
        c.lastProposal = uint40(block.timestamp);
        c.excessIndex = WAD;
        c.highWaterMark = WAD;

        if (bondShares != 0) _transfer(msg.sender, address(this), bondShares);
        emit CuratorRegistered(id, msg.sender, bondShares, metadataURI);
        emit RangeProposed(id, tickLower, tickUpper, feeVote);
    }

    /// @notice The ONLY power a curator has: propose the range (and fee vote) its slice uses from the next roll.
    function proposeRange(uint256 id, int24 tickLower, int24 tickUpper, uint24 feeVote) external {
        Curator storage c = _ownedCurator(id);
        if (block.timestamp < uint256(c.lastProposal) + _config.proposalCooldown) revert ProposalCooldown();
        _validateProposal(tickLower, tickUpper, feeVote);
        c.nextTickLower = tickLower;
        c.nextTickUpper = tickUpper;
        c.feeVote = feeVote;
        c.lastProposal = uint40(block.timestamp);
        emit RangeProposed(id, tickLower, tickUpper, feeVote);
    }

    /// @notice Retires a curator; at the next roll its slice is unwound and scored one last time, and its bond returned.
    function retire(uint256 id) external {
        _ownedCurator(id).retiring = true;
        emit CuratorRetiring(id);
    }

    function _ownedCurator(uint256 id) internal view returns (Curator storage c) {
        if (id == 0) revert BenchmarkImmutable();
        c = _curators[id];
        if (c.owner != msg.sender) revert NotCurator();
        if (!c.active || c.retiring) revert CuratorInactive();
    }

    /// @dev Mandate checks: aligned, inside usable ticks, wide enough, centred near the oracle, fee in bounds.
    function _validateProposal(int24 tickLower, int24 tickUpper, uint24 feeVote) internal view {
        int24 ts = _poolKey.tickSpacing;
        if (
            tickLower >= tickUpper || tickLower % ts != 0 || tickUpper % ts != 0
                || tickLower < TickMath.minUsableTick(ts) || tickUpper > TickMath.maxUsableTick(ts)
        ) revert InvalidRange();
        if (tickUpper - tickLower < _config.minWidthTicks) revert RangeTooNarrow();
        int256 centre = (int256(tickLower) + int256(tickUpper)) / 2;
        if (_absDiff(centre, SliceLib.tickAt(_oraclePrice())) > uint256(int256(_config.maxCenterDeviationTicks))) {
            revert RangeOffCenter();
        }
        if (feeVote < _config.minFee || feeVote > _config.maxFee) revert FeeVoteOutOfBounds();
    }

    /*//////////////////////////////////////////////////////////////
                           DEPOSIT / WITHDRAW
    //////////////////////////////////////////////////////////////*/

    /// @notice Deposits both tokens (any ratio) priced at oracle NAV. Funds wait as ERC-6909 claims until the next roll.
    /// @param amount0 token0 to pull (requires ERC-20 approval to this hook).
    /// @param amount1 token1 to pull.
    /// @param minShares Slippage bound.
    /// @param receiver Recipient of the shares.
    function deposit(uint256 amount0, uint256 amount1, uint256 minShares, address receiver)
        external
        nonReentrant
        returns (uint256 shares)
    {
        if (amount0 != 0) {
            Currency.unwrap(_poolKey.currency0).safeTransferFrom(msg.sender, address(this), amount0);
        }
        if (amount1 != 0) Currency.unwrap(_poolKey.currency1).safeTransferFrom(msg.sender, address(this), amount1);
        shares = _deposit(amount0, amount1, minShares, receiver);
    }

    /// @notice Burns `shares` and returns the pro-rata slice of EVERY position plus idle, in kind, immediately.
    /// @dev Reads no price, so it works with a stale/broken oracle and with hostile curators; cannot be paused.
    function withdraw(uint256 shares, uint256 min0, uint256 min1, address receiver)
        external
        nonReentrant
        returns (uint256 amount0, uint256 amount1)
    {
        if (shares == 0) revert ZeroShares();
        uint256 supply = totalSupply();
        _burn(msg.sender, shares);
        (amount0, amount1) = abi.decode(
            poolManager.unlock(abi.encode(Action.WITHDRAW, abi.encode(shares, supply, receiver))), (uint256, uint256)
        );
        if (amount0 < min0 || amount1 < min1) revert Slippage();
        emit Withdraw(msg.sender, receiver, shares, amount0, amount1);
    }

    function _deposit(uint256 amount0, uint256 amount1, uint256 minShares, address receiver)
        internal
        returns (uint256 shares)
    {
        if (!initialized) revert NotInitialized();
        if (depositsPaused) revert DepositsArePaused();
        uint160 p = _oraclePrice();
        _checkSpot(p, _config.maxDepositDeviationTicks);
        uint256 navBefore = _nav(p); // tokens just pulled are plain ERC-20 balance, not yet counted
        uint256 value = SleeveMath.value(amount0, amount1, p);
        uint256 supply = totalSupply();
        if (supply == 0 && value < _config.minFirstDeposit) revert FirstDepositTooSmall();
        shares = value.mulDiv(supply + VIRTUAL_SHARES, navBefore + VIRTUAL_ASSETS); // rounds down: vault-favourable
        if (shares == 0) revert ZeroShares();
        if (shares < minShares) revert Slippage();
        poolManager.unlock(abi.encode(Action.DEPOSIT, abi.encode(amount0, amount1)));
        _mint(receiver, shares);
        emit Deposit(msg.sender, receiver, amount0, amount1, value, shares);
    }

    /*//////////////////////////////////////////////////////////////
                                  ROLL
    //////////////////////////////////////////////////////////////*/

    /// @notice Permissionless epoch roll: score every slice vs hodl at the oracle price, Hedge-update weights,
    ///         pay performance fees, and redeploy all slices at their curators' latest ranges — in ONE unlock.
    /// @dev The first roll may happen any time after initialisation (bootstrap); later rolls need `epochLength`.
    function rollEpoch() external nonReentrant {
        if (!initialized) revert NotInitialized();
        if (epoch != 0 && block.timestamp < uint256(epochStart) + _config.epochLength) revert EpochNotOver();
        poolManager.unlock(abi.encode(Action.ROLL, abi.encode(msg.sender)));
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        (Action action, bytes memory payload) = abi.decode(data, (Action, bytes));
        if (action == Action.DEPOSIT) {
            (uint256 a0, uint256 a1) = abi.decode(payload, (uint256, uint256));
            _toClaims(_poolKey.currency0, a0);
            _toClaims(_poolKey.currency1, a1);
            return "";
        }
        if (action == Action.WITHDRAW) {
            (uint256 shares, uint256 supply, address receiver) = abi.decode(payload, (uint256, uint256, address));
            (uint256 a0, uint256 a1) = _withdrawInKind(shares, supply, receiver);
            return abi.encode(a0, a1);
        }
        _roll(abi.decode(payload, (address)));
        return "";
    }

    /// @dev Pays `amount` of hook-held ERC-20 into the PoolManager and mints the same amount of ERC-6909 claims.
    function _toClaims(Currency currency, uint256 amount) internal {
        if (amount == 0) return;
        poolManager.sync(currency);
        Currency.unwrap(currency).safeTransfer(address(poolManager), amount);
        poolManager.settle();
        poolManager.mint(address(this), currency.toId(), amount);
    }

    /// @dev Sends `amount` of `currency` owed by the PoolManager to `to` as ERC-20.
    function _take(Currency currency, address to, uint256 amount) internal {
        if (amount != 0) poolManager.take(currency, to, amount);
    }

    function _withdrawInKind(uint256 shares, uint256 supply, address receiver)
        internal
        returns (uint256 out0, uint256 out1)
    {
        uint256 denom = supply + VIRTUAL_SHARES;
        PoolKey memory key = _poolKey;
        uint256[4] memory acc = _withdrawSlices(shares, denom); // [out0, out1, kept0, kept1]
        uint256 idleShare0 = _idle(key.currency0).mulDiv(shares, denom);
        uint256 idleShare1 = _idle(key.currency1).mulDiv(shares, denom);
        out0 = acc[0] + idleShare0;
        out1 = acc[1] + idleShare1;
        // settle net: fees kept by remaining holders become claims, the withdrawer's idle share is burned
        _settleClaims(key.currency0, int256(acc[2]) - int256(idleShare0));
        _settleClaims(key.currency1, int256(acc[3]) - int256(idleShare1));
        _take(key.currency0, receiver, out0);
        _take(key.currency1, receiver, out1);
    }

    /// @dev Pro-rata removal from every slice; returns [out0, out1, kept0, kept1] summed over slices.
    function _withdrawSlices(uint256 shares, uint256 denom) internal returns (uint256[4] memory acc) {
        uint256 n = curatorCount;
        for (uint256 i; i < n; ++i) {
            uint256[4] memory r = SliceLib.withdraw(poolManager, _poolKey, _curators[i], i, shares, denom);
            for (uint256 k; k < 4; ++k) {
                acc[k] += r[k];
            }
        }
    }

    function _roll(address keeper) internal {
        Config memory cfg = _config;
        RollCtx memory ctx;
        ctx.sqrtOracle = _oraclePrice();
        (ctx.sqrtSpot, ctx.spotTick,,) = poolManager.getSlot0(poolId);
        _checkSpot(ctx.sqrtOracle, cfg.maxRollDeviationTicks);
        ctx.n = curatorCount;
        ctx.nextEpoch = uint256(epoch) + 1;
        ctx.idle0 = _idle(_poolKey.currency0);
        ctx.idle1 = _idle(_poolKey.currency1);
        ctx.avail0 = ctx.idle0;
        ctx.avail1 = ctx.idle1;
        ctx.active = new bool[](ctx.n);
        ctx.h = new SliceLib.Harvest[](ctx.n);

        // 1. remove + score every slice
        _harvest(ctx, cfg);
        // 2. Hedge update -> allocations (retirements processed here)
        uint256[] memory alloc = _reweight(ctx, cfg);
        // 3. keeper reward: a small cut of the fees collected at this roll, paid in kind
        uint256 k0 = ctx.fresh0 * cfg.keeperFeeBps / 10_000;
        uint256 k1 = ctx.fresh1 * cfg.keeperFeeBps / 10_000;
        ctx.avail0 -= k0;
        ctx.avail1 -= k1;
        ctx.nav = SleeveMath.value(ctx.avail0, ctx.avail1, ctx.sqrtOracle);
        // 4. performance fees as freshly minted shares (high-water mark)
        _payPerformanceFees(ctx);
        // 5. re-add every slice at its curator's latest range with its target capital
        _deploy(ctx, alloc);
        // 6. settle only the NET change of the idle buffer; keeper reward leaves as ERC-20
        _settleClaims(_poolKey.currency0, int256(ctx.avail0) - int256(ctx.idle0));
        _settleClaims(_poolKey.currency1, int256(ctx.avail1) - int256(ctx.idle1));
        _take(_poolKey.currency0, keeper, k0);
        _take(_poolKey.currency1, keeper, k1);
        // 7. curated fee + epoch bookkeeping
        _updateFee(ctx.n, alloc, cfg);
        epoch = uint32(ctx.nextEpoch);
        epochStart = uint64(block.timestamp);
        epochStartSqrtPrice = ctx.sqrtOracle;
        emit EpochRolled(
            ctx.nextEpoch,
            keeper,
            ctx.sqrtOracle,
            ctx.spotTick,
            ctx.nav,
            totalSupply(),
            curatedFee,
            ctx.avail0,
            ctx.avail1
        );
    }

    /// @dev Removes every slice (collecting its fees) and scores it vs hodl at the oracle price.
    function _harvest(RollCtx memory ctx, Config memory cfg) internal {
        uint160 startP = epochStartSqrtPrice;
        for (uint256 i; i < ctx.n; ++i) {
            Curator storage c = _curators[i];
            ctx.active[i] = c.active;
            if (c.liquidity == 0) continue;
            SliceLib.Harvest memory h =
                SliceLib.harvest(poolManager, _poolKey, c, i, startP, ctx.sqrtOracle, cfg.perfFeeBps);
            ctx.h[i] = h;
            ctx.avail0 += h.amount0;
            ctx.avail1 += h.amount1;
            ctx.fresh0 += h.fees0;
            ctx.fresh1 += h.fees1;
        }
    }

    /// @dev Retires curators that asked to, then Hedge-updates weights and maps them to allocations.
    function _reweight(RollCtx memory ctx, Config memory cfg) internal returns (uint256[] memory alloc) {
        uint256[] memory w = new uint256[](ctx.n);
        int256[] memory scores = new int256[](ctx.n);
        for (uint256 i; i < ctx.n; ++i) {
            Curator storage c = _curators[i];
            if (c.retiring && c.active) {
                c.active = false;
                ctx.active[i] = false;
                uint256 bond = c.bondShares;
                c.bondShares = 0;
                c.weight = 0;
                c.alloc = 0;
                if (bond != 0) _transfer(address(this), c.owner, bond);
                emit CuratorRetired(i, bond);
            }
            w[i] = c.weight;
            scores[i] = ctx.h[i].score;
        }
        w = Hedge.update(w, scores, ctx.active, cfg.etaWad, cfg.clipWad, cfg.minWeightWad);
        alloc = Hedge.allocate(w, ctx.active, cfg.floorWad, cfg.capWad);
        for (uint256 i; i < ctx.n; ++i) {
            _curators[i].weight = w[i];
            _curators[i].alloc = alloc[i];
            SliceLib.Harvest memory h = ctx.h[i];
            if (h.vStart != 0 || h.amount0 != 0 || h.amount1 != 0) {
                emit CuratorScored(ctx.nextEpoch, i, h.score, h.excess, h.vStart, h.vFees, w[i], alloc[i]);
            }
        }
    }

    /// @dev Mints performance-fee shares so each curator receives `perfValue` of NAV (dilution formula).
    function _payPerformanceFees(RollCtx memory ctx) internal {
        uint256 total;
        for (uint256 i; i < ctx.n; ++i) {
            total += ctx.h[i].perfValue;
        }
        if (total == 0 || total >= ctx.nav) return;
        uint256 supply = totalSupply();
        for (uint256 i; i < ctx.n; ++i) {
            uint256 v = ctx.h[i].perfValue;
            if (v == 0) continue;
            uint256 s = v.mulDiv(supply + VIRTUAL_SHARES, ctx.nav - total);
            address to = _curators[i].owner;
            _mint(to, s);
            emit PerformanceFeePaid(ctx.nextEpoch, i, to, s);
        }
    }

    /// @dev Re-adds every active slice with its target capital. Liquidity is sized at spot (where the PoolManager
    ///      prices the add) and scaled down uniformly to the inventory available; the leftover stays idle as
    ///      ERC-6909 claims. Snapshots for next epoch's score use the ORACLE price.
    function _deploy(RollCtx memory ctx, uint256[] memory alloc) internal {
        uint256[] memory liq = new uint256[](ctx.n);
        uint256[2] memory need;
        for (uint256 i; i < ctx.n; ++i) {
            if (!ctx.active[i] || alloc[i] == 0) continue;
            uint256[3] memory p =
                SliceLib.plan(_curators[i], ctx.sqrtSpot, ctx.sqrtOracle, ctx.nav.mulDiv(alloc[i], WAD));
            liq[i] = p[0];
            need[0] += p[1];
            need[1] += p[2];
        }
        uint256 scale = FixedPointMathLib.min(_fit(ctx.avail0, need[0], ctx.n), _fit(ctx.avail1, need[1], ctx.n));
        scale = scale.mulDiv(WAD - DEPLOY_HAIRCUT, WAD);
        for (uint256 i; i < ctx.n; ++i) {
            uint256 L = liq[i].mulDiv(scale, WAD);
            if (L != 0) _addSlice(ctx, i, uint128(L));
        }
    }

    function _addSlice(RollCtx memory ctx, uint256 i, uint128 L) internal {
        (uint256 s0, uint256 s1) =
            SliceLib.add(poolManager, _poolKey, _curators[i], i, L, ctx.sqrtOracle, ctx.nextEpoch);
        ctx.avail0 -= s0;
        ctx.avail1 -= s1;
    }

    /// @dev Largest WAD scale such that `need · scale` fits in `avail` minus a few wei of round-up margin.
    function _fit(uint256 avail, uint256 need, uint256 n) internal pure returns (uint256) {
        if (need == 0) return WAD;
        uint256 margin = 2 * n + 2;
        return FixedPointMathLib.min(WAD, (avail > margin ? avail - margin : 0).mulDiv(WAD, need));
    }

    /// @dev Capital-weighted median of curators' fee votes (inactive ones have zero allocation).
    function _updateFee(uint256 n, uint256[] memory alloc, Config memory cfg) internal {
        uint24[] memory votes = new uint24[](n);
        for (uint256 i; i < n; ++i) {
            votes[i] = _curators[i].feeVote;
        }
        curatedFee = CuratedFee.weightedMedian(votes, alloc, cfg.minFee, cfg.maxFee, cfg.defaultFee);
    }

    /// @dev Closes the hook's open delta for `currency` against its ERC-6909 claims (mint if owed, burn if owing).
    function _settleClaims(Currency currency, int256 delta) internal {
        if (delta > 0) poolManager.mint(address(this), currency.toId(), uint256(delta));
        else if (delta < 0) poolManager.burn(address(this), currency.toId(), uint256(-delta));
    }

    /*//////////////////////////////////////////////////////////////
                                  VIEWS
    //////////////////////////////////////////////////////////////*/

    /// @notice Net asset value in token1 units at the oracle price (positions + uncollected fees + idle claims).
    function totalValue() external view returns (uint256) {
        return _nav(_oraclePrice());
    }

    /// @notice Idle ERC-6909 claims held by the hook.
    function idleBalances() external view returns (uint256 idle0, uint256 idle1) {
        return (_idle(_poolKey.currency0), _idle(_poolKey.currency1));
    }

    /// @notice Full curator record.
    function getCurator(uint256 id) external view returns (Curator memory) {
        return _curators[id];
    }

    /// @notice Immutable configuration.
    function config() external view returns (Config memory) {
        return _config;
    }

    /// @notice The pool key this hook serves.
    function poolKey() external view returns (PoolKey memory) {
        return _poolKey;
    }

    /// @notice Seconds until `rollEpoch` is callable (0 when due).
    function timeUntilRoll() external view returns (uint256) {
        if (epoch == 0) return 0;
        uint256 due = uint256(epochStart) + _config.epochLength;
        return block.timestamp >= due ? 0 : due - block.timestamp;
    }

    /// @inheritdoc ERC20
    function name() public pure override returns (string memory) {
        return "NoRegret LP";
    }

    /// @inheritdoc ERC20
    function symbol() public pure override returns (string memory) {
        return "nrLP";
    }

    /*//////////////////////////////////////////////////////////////
                                INTERNALS
    //////////////////////////////////////////////////////////////*/

    function _nav(uint160 p) internal view returns (uint256 v) {
        v = SleeveMath.value(_idle(_poolKey.currency0), _idle(_poolKey.currency1), p);
        uint256 n = curatorCount;
        for (uint256 i; i < n; ++i) {
            v += SliceLib.value(poolManager, poolId, _curators[i], i, p);
        }
    }

    function _idle(Currency currency) internal view returns (uint256) {
        return poolManager.balanceOf(address(this), currency.toId());
    }

    /// @dev Fresh oracle price or revert.
    function _oraclePrice() internal view returns (uint160 p) {
        uint256 updatedAt;
        (p, updatedAt) = oracle.latestSqrtPriceX96();
        if (updatedAt + _config.maxOracleAge < block.timestamp) revert StaleOracle();
    }

    /// @dev Reverts if the pool's spot tick is more than `maxDev` ticks from the oracle tick.
    function _checkSpot(uint160 oracleSqrtPrice, int24 maxDev) internal view {
        (, int24 spotTick,,) = poolManager.getSlot0(poolId);
        if (_absDiff(spotTick, SliceLib.tickAt(oracleSqrtPrice)) > uint256(int256(maxDev))) {
            revert SpotDeviatesFromOracle();
        }
    }

    function _absDiff(int256 a, int256 b) internal pure returns (uint256) {
        return a > b ? uint256(a - b) : uint256(b - a);
    }

    /// @dev Always use transient storage for the reentrancy guard (the hook already requires Cancun).
    function _useTransientReentrancyGuardOnlyOnMainnet() internal pure override returns (bool) {
        return false;
    }
}
