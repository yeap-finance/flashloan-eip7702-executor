// SPDX-License-Identifier: MIT AND Apache-2.0
pragma solidity 0.8.23;

import { Script } from "forge-std/Script.sol";
import { console2 } from "forge-std/console2.sol";

import { IMorpho } from "@morpho-blue/interfaces/IMorpho.sol";

import { MorphoFlashLoanEIP7702Executor } from "../src/MorphoFlashLoanEIP7702Executor.sol";

/**
 * @title DeployMorphoFlashLoanEIP7702Executor
 * @notice Deploys the standalone MorphoFlashLoanEIP7702Executor implementation.
 * @dev Required env vars:
 * - MORPHO_ADDRESS: Morpho core contract address for the target chain.
 *
 * Example:
 * source .env && forge script script/DeployMorphoFlashLoanEIP7702Executor.s.sol:DeployMorphoFlashLoanEIP7702Executor \
 *   --rpc-url <rpc_url> \
 *   --private-key $PRIVATE_KEY \
 *   --broadcast
 */
contract DeployMorphoFlashLoanEIP7702Executor is Script {
    string internal constant CONTRACT_NAME = "MorphoFlashLoanEIP7702Executor";

    IMorpho internal morpho;

    function setUp() public {
        morpho = IMorpho(vm.envAddress("MORPHO_ADDRESS"));

        console2.log("~~~");
        console2.log("Morpho:", address(morpho));
        console2.log("Chain ID:", block.chainid);
    }

    function run() public returns (MorphoFlashLoanEIP7702Executor deployed_) {
        vm.startBroadcast();
        deployed_ = new MorphoFlashLoanEIP7702Executor(morpho);
        vm.stopBroadcast();

        console2.log("~~~");
        console2.log("MorphoFlashLoanEIP7702Executor:", address(deployed_));

        _writeDeployment(address(deployed_));
    }

    function _writeDeployment(address deployedAddress_) internal {
        string memory chainId_ = vm.toString(block.chainid);
        string memory dir_ = string.concat("deployments/", chainId_);
        string memory path_ = string.concat(dir_, "/", CONTRACT_NAME, ".json");

        vm.createDir(dir_, true);

        string memory objectKey_ = "deployment";
        vm.serializeString(objectKey_, "contractName", CONTRACT_NAME);
        vm.serializeUint(objectKey_, "chainId", block.chainid);
        vm.serializeAddress(objectKey_, "executor", deployedAddress_);
        string memory json_ = vm.serializeAddress(objectKey_, "morpho", address(morpho));

        vm.writeJson(json_, path_);

        console2.log("Deployment file:", path_);
    }
}