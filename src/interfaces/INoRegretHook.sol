// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

/// @title INoRegretHook
/// @notice Types, events and errors of the NoRegret curated-liquidity hook.
interface INoRegretHook {
    /// @notice Immutable strategy and safety parameters (fixed at deployment; no admin can change them).
    struct Config {
        uint32 epochLength; // seconds between rolls
        uint32 proposalCooldown; // min seconds between a curator's proposals
        uint32 maxOracleAge; // reject oracle prices older than this
        int24 minWidthTicks; // narrowest range a curator may propose
        int24 maxCenterDeviationTicks; // |range centre - oracle tick| bound at proposal time
        int24 maxRollDeviationTicks; // |spot tick - oracle tick| bound for rollEpoch
        int24 maxDepositDeviationTicks; // |spot tick - oracle tick| bound for deposits
        uint24 minFee; // curated fee bounds (pips)
        uint24 maxFee;
        uint24 defaultFee; // benchmark's vote and fallback
        uint16 perfFeeBps; // performance fee on positive excess return vs hodl
        uint16 keeperFeeBps; // share of fees collected at a roll paid to its caller
        uint96 etaWad; // Hedge learning rate
        uint64 clipWad; // score clip per epoch
        uint64 minWeightWad; // fixed-share minimum weight
        uint64 floorWad; // trial slice / minimum allocation per active curator
        uint64 capWad; // maximum allocation per curator
        uint128 minBondShares; // bond required to register as curator
        uint128 minFirstDeposit; // minimum token1-value of the very first deposit
    }

    /// @notice One curator slot. Slot 0 is the passive full-range benchmark, owned by nobody.
    struct Curator {
        address owner;
        uint24 feeVote;
        int24 tickLower; // range deployed this epoch
        int24 tickUpper;
        bool active;
        bool retiring;
        int24 nextTickLower; // proposed range, applied at the next roll
        int24 nextTickUpper;
        uint40 lastProposal;
        uint128 liquidity; // liquidity currently deployed (position salt = bytes32(id))
        uint128 bondShares;
        uint256 weight; // Hedge weight (WAD, sums to 1 over active curators)
        uint256 alloc; // capital allocation (WAD, sums to 1 over active curators)
        uint256 start0; // token amounts of the slice at the epoch-start oracle price
        uint256 start1;
        uint256 fees0; // fees retained by the slice from mid-epoch withdrawals (for scoring)
        uint256 fees1;
        uint256 excessIndex; // compounding index of (1 + score) per epoch, WAD
        uint256 highWaterMark; // performance fee is only charged above this index
        int256 lastScore; // last epoch's score (WAD)
    }

    enum Action {
        DEPOSIT,
        WITHDRAW,
        ROLL
    }

    event PoolInitialized(PoolId indexed poolId, uint160 sqrtPriceX96, int24 tickSpacing);
    event CuratorRegistered(uint256 indexed id, address indexed owner, uint256 bondShares, string metadataURI);
    event RangeProposed(uint256 indexed id, int24 tickLower, int24 tickUpper, uint24 feeVote);
    event CuratorRetiring(uint256 indexed id);
    event CuratorRetired(uint256 indexed id, uint256 bondReturned);
    event Deposit(
        address indexed sender,
        address indexed receiver,
        uint256 amount0,
        uint256 amount1,
        uint256 value,
        uint256 shares
    );
    event Withdraw(address indexed owner, address indexed receiver, uint256 shares, uint256 amount0, uint256 amount1);
    event CuratorScored(
        uint256 indexed epoch,
        uint256 indexed id,
        int256 scoreWad,
        int256 excess,
        uint256 vStart,
        uint256 vFees,
        uint256 weight,
        uint256 alloc
    );
    event SliceDeployed(
        uint256 indexed epoch, uint256 indexed id, int24 tickLower, int24 tickUpper, uint128 liquidity, uint256 value
    );
    event PerformanceFeePaid(uint256 indexed epoch, uint256 indexed id, address indexed to, uint256 shares);
    event EpochRolled(
        uint256 indexed epoch,
        address indexed keeper,
        uint160 oracleSqrtPriceX96,
        int24 spotTick,
        uint256 nav,
        uint256 totalSupply,
        uint24 curatedFee,
        uint256 idle0,
        uint256 idle1
    );
    event DepositsPaused(bool paused);

    error AlreadyInitialized();
    error NotInitialized();
    error OnlyViaInitializePool();
    error InvalidConfig();
    error NotOwner();
    error NotCurator();
    error TooManyCurators();
    error BondTooSmall();
    error InvalidRange();
    error RangeTooNarrow();
    error RangeOffCenter();
    error FeeVoteOutOfBounds();
    error ProposalCooldown();
    error CuratorInactive();
    error BenchmarkImmutable();
    error EpochNotOver();
    error SpotDeviatesFromOracle();
    error StaleOracle();
    error DepositsArePaused();
    error ZeroShares();
    error FirstDepositTooSmall();
    error Slippage();
    error InvalidPermit2Batch();
    error UnexpectedUnlock();
}
