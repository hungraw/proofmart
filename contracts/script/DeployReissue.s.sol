// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Script} from "forge-std/Script.sol";
import {PoidhV2Reissue} from "../src/PoidhV2Reissue.sol";

/// Deploys through the CREATE2 factory, so the address is known before deploy (predict() gives it).
/// Usage: forge script script/DeployReissue.s.sol --rpc-url <arbitrum or base rpc> --broadcast --gas-estimate-multiplier 105
/// (the largest batch is estimated at 15.7M gas; 130% or even 115% would ask for more than the 16.77M per-transaction cap).
/// Rerunning after a failure resumes from the next unminted batch.
/// Arbitrum: forge estimates the mints against the live chain, where the contract does not exist yet, so create it first.
/// Run once without --broadcast, send the first transaction of broadcast/DeployReissue.s.sol/42161/dry-run/run-latest.json
/// with `cast send <factory> <its input>`, then run with --broadcast: the script finds the code and only mints.
contract DeployReissue is Script {
    uint256 constant BATCH = 40;

    function run() external returns (PoidhV2Reissue reissue) {
        string memory chain = block.chainid == 42161 ? "arbitrum" : block.chainid == 8453 ? "base" : "";
        require(bytes(chain).length != 0, "unsupported chain");
        (address original, address receiver, PoidhV2Reissue.Copy[][] memory batches) = load(chain);
        bytes32[] memory h = hashes(batches);
        address at = addressOf(original, chain, receiver, h);
        vm.startBroadcast();
        reissue = at.code.length == 0 ? new PoidhV2Reissue{salt: 0}(original, chain, receiver, h) : PoidhV2Reissue(at);
        for (uint256 i = reissue.mintedBatches(); i < batches.length; ++i) reissue.mint(batches[i]);
        vm.stopBroadcast();
    }

    function predict(string calldata chain) external view returns (address) {
        (address original, address receiver, PoidhV2Reissue.Copy[][] memory batches) = load(chain);
        return addressOf(original, chain, receiver, hashes(batches));
    }

    function addressOf(address original, string memory chain, address receiver, bytes32[] memory h)
        internal
        pure
        returns (address)
    {
        bytes memory init = abi.encodePacked(type(PoidhV2Reissue).creationCode, abi.encode(original, chain, receiver, h));
        return vm.computeCreate2Address(0, keccak256(init), CREATE2_FACTORY);
    }

    function load(string memory chain)
        public
        view
        returns (address original, address receiver, PoidhV2Reissue.Copy[][] memory batches)
    {
        string memory json = vm.readFile(string.concat("../remint/", chain, ".json"));
        original = vm.parseJsonAddress(json, ".original");
        receiver = vm.parseJsonAddress(json, ".royaltyReceiver");
        PoidhV2Reissue.Copy[] memory all = abi.decode(
            vm.parseJsonTypeArray(
                json,
                ".copies",
                "Copy(address to,uint256 id,uint256 bountyId,string name,string description,string image)"
            ),
            (PoidhV2Reissue.Copy[])
        );
        batches = new PoidhV2Reissue.Copy[][]((all.length + BATCH - 1) / BATCH);
        for (uint256 b; b < batches.length; ++b) {
            uint256 size = b == batches.length - 1 ? all.length - b * BATCH : BATCH;
            batches[b] = new PoidhV2Reissue.Copy[](size);
            for (uint256 i; i < size; ++i) batches[b][i] = all[b * BATCH + i];
        }
    }

    function hashes(PoidhV2Reissue.Copy[][] memory batches) public pure returns (bytes32[] memory h) {
        h = new bytes32[](batches.length);
        for (uint256 i; i < batches.length; ++i) h[i] = keccak256(abi.encode(batches[i]));
    }
}
