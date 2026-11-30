// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/// @title MockOracle
/// @notice Push oracle for tests, the simulation and testnet demos. An owner manages a set of "pushers"
///         (e.g. the keeper bot mirroring a reference market) who post prices.
/// @dev NOT for production value: whoever controls a pusher controls valuations. Mainnet uses
///      ChainlinkOracleAdapter. This is stated in the README.
contract MockOracle is IPriceOracle {
    address public owner;
    mapping(address => bool) public isPusher;
    uint160 public sqrtPriceX96;
    uint256 public updatedAt;

    event PriceUpdated(uint160 sqrtPriceX96, int24 tick, uint256 updatedAt);
    event PusherSet(address indexed pusher, bool allowed);
    event OwnershipTransferred(address indexed from, address indexed to);

    error NotOwner();
    error NotPusher();
    error InvalidPrice();

    constructor(uint160 initialSqrtPriceX96) {
        owner = msg.sender;
        isPusher[msg.sender] = true;
        _set(initialSqrtPriceX96);
    }

    /// @inheritdoc IPriceOracle
    function latestSqrtPriceX96() external view returns (uint160, uint256) {
        return (sqrtPriceX96, updatedAt);
    }

    /// @notice Posts a new price as sqrtPriceX96.
    function setSqrtPriceX96(uint160 newSqrtPriceX96) external {
        if (!isPusher[msg.sender]) revert NotPusher();
        _set(newSqrtPriceX96);
    }

    /// @notice Posts a new price as a tick (price = 1.0001^tick).
    function setTick(int24 tick) external {
        if (!isPusher[msg.sender]) revert NotPusher();
        _set(TickMath.getSqrtPriceAtTick(tick));
    }

    /// @notice Grants or revokes pusher rights.
    function setPusher(address pusher, bool allowed) external {
        if (msg.sender != owner) revert NotOwner();
        isPusher[pusher] = allowed;
        emit PusherSet(pusher, allowed);
    }

    /// @notice Transfers oracle ownership.
    function transferOwnership(address newOwner) external {
        if (msg.sender != owner) revert NotOwner();
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }

    function _set(uint160 p) internal {
        if (p < TickMath.MIN_SQRT_PRICE || p >= TickMath.MAX_SQRT_PRICE) revert InvalidPrice();
        sqrtPriceX96 = p;
        updatedAt = block.timestamp;
        emit PriceUpdated(p, TickMath.getTickAtSqrtPrice(p), block.timestamp);
    }
}
