// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ISignatureTransfer} from "permit2/src/interfaces/ISignatureTransfer.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

import {NoRegretHook} from "../NoRegretHook.sol";
import {INoRegretHook} from "../interfaces/INoRegretHook.sol";

/// @title NoRegretRouter
/// @notice Signature-based deposits: one Permit2 batch signature pulls both tokens, no ERC-20 approval to the vault.
/// @dev Stateless pass-through: tokens arrive from Permit2 and leave to the hook in the same call; shares are minted
///      straight to `receiver`. Kept outside the hook so the hook stays under the EIP-170 size limit.
contract NoRegretRouter {
    using SafeTransferLib for address;

    ISignatureTransfer public immutable permit2;
    NoRegretHook public immutable hook;

    constructor(ISignatureTransfer _permit2, NoRegretHook _hook) {
        permit2 = _permit2;
        hook = _hook;
    }

    /// @notice Deposits `permit.permitted[0..1]` (token0, token1) into NoRegret for `receiver`.
    /// @param permit Permit2 batch: `permitted` must be exactly [token0, token1]; the router is the signed spender.
    /// @param signature The owner's Permit2 signature.
    /// @param minShares Slippage bound forwarded to the hook.
    /// @param receiver Recipient of the vault shares.
    function depositWithPermit2(
        ISignatureTransfer.PermitBatchTransferFrom calldata permit,
        bytes calldata signature,
        uint256 minShares,
        address receiver
    ) external returns (uint256 shares) {
        PoolKey memory key = hook.poolKey();
        address t0 = Currency.unwrap(key.currency0);
        address t1 = Currency.unwrap(key.currency1);
        if (permit.permitted.length != 2 || permit.permitted[0].token != t0 || permit.permitted[1].token != t1) {
            revert INoRegretHook.InvalidPermit2Batch();
        }
        uint256 a0 = permit.permitted[0].amount;
        uint256 a1 = permit.permitted[1].amount;
        ISignatureTransfer.SignatureTransferDetails[] memory details =
            new ISignatureTransfer.SignatureTransferDetails[](2);
        details[0] = ISignatureTransfer.SignatureTransferDetails(address(this), a0);
        details[1] = ISignatureTransfer.SignatureTransferDetails(address(this), a1);
        permit2.permitTransferFrom(permit, details, msg.sender, signature);
        t0.safeApprove(address(hook), a0);
        t1.safeApprove(address(hook), a1);
        shares = hook.deposit(a0, a1, minShares, receiver);
    }
}
