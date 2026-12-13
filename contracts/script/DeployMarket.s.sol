// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Script} from "forge-std/Script.sol";
import {PoidhMarket} from "../src/PoidhMarket.sol";

/// Deploys through the CREATE2 factory with salt 0: the same address on Arbitrum, Base and Ethereum.
/// Usage: forge script script/DeployMarket.s.sol --rpc-url <rpc> --broadcast
contract DeployMarket is Script {
    function run() external returns (PoidhMarket market) {
        vm.broadcast();
        market = new PoidhMarket{salt: 0}();
    }

    function predict() external pure returns (address) {
        return vm.computeCreate2Address(0, keccak256(type(PoidhMarket).creationCode), CREATE2_FACTORY);
    }
}
