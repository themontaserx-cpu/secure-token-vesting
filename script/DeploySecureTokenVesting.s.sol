// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {SecureTokenVesting} from "../src/SecureTokenVesting.sol";

contract DeploySecureTokenVesting is Script {
    function run() external returns (SecureTokenVesting vesting) {
        address token = vm.envAddress("TOKEN_ADDRESS");
        address initialOwner = vm.envOr("INITIAL_OWNER", msg.sender);

        vm.startBroadcast();
        vesting = new SecureTokenVesting(token, initialOwner);
        vm.stopBroadcast();
    }
}
