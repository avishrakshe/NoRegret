// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";

import {NoRegretHook} from "../src/NoRegretHook.sol";

/// @notice forge script script/02_RollEpoch.s.sol --rpc-url unichain_sepolia --broadcast
/// @dev Anyone may roll; the caller earns the keeper reward. Prefer agents/src/keeper.ts for continuous operation.
contract RollEpoch is Script {
    function run() external {
        string memory json = vm.readFile(string.concat("deployments/", vm.toString(block.chainid), ".noregret.json"));
        NoRegretHook hook = NoRegretHook(vm.parseJsonAddress(json, ".hook"));
        uint256 wait = hook.timeUntilRoll();
        if (wait != 0) {
            console2.log("epoch not over, seconds left:", wait);
            return;
        }
        vm.broadcast(vm.envUint("PRIVATE_KEY"));
        hook.rollEpoch();
        console2.log("rolled epoch", hook.epoch());
    }
}
