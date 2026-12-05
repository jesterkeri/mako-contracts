// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";

/// Codex EXCHANGE_DEPLOY R1 F1: a clean checkout with the OpenZeppelin submodule's own libraries checked out got three
/// extra auto-detected remappings, which change the compiler metadata, so the build was not the deployed one. The
/// remappings are now pinned in foundry.toml (auto-detection off). This test rebuilds both contracts from this checkout
/// and requires each to equal, byte for byte and metadata included, the creation input in the broadcast record of the
/// Monad testnet deployment (2026-12-05).
contract DeployExchangeV1BuildTest is Test {
    string constant RECORD = "broadcast/DeployExchangeV1.s.sol/10143/run-latest.json";
    address constant ADMIN = 0x2760a44a6b3c7147F4179672D07adcB6c0f214D7;
    address constant USDC = 0x534b2f3A21130d7a60830c2Df862319e593943A3;

    function deployedInput(uint256 i, string memory name) internal view returns (bytes memory) {
        string memory json = vm.readFile(RECORD);
        string memory key = string.concat(".transactions[", vm.toString(i), "]");
        assertEq(vm.parseJsonString(json, string.concat(key, ".contractName")), name);
        return vm.parseJsonBytes(json, string.concat(key, ".transaction.input"));
    }

    function test_thisBuildIsTheDeployedExchange() public view {
        bytes memory built =
            abi.encodePacked(vm.getCode("MakoOutcomeExchangeV1.sol:MakoOutcomeExchangeV1"), abi.encode(USDC, ADMIN));
        assertEq(keccak256(built), keccak256(deployedInput(0, "MakoOutcomeExchangeV1")));
    }

    function test_thisBuildIsTheDeployedFunder() public view {
        bytes memory built = abi.encodePacked(vm.getCode("MakoFunder.sol:MakoFunder"), abi.encode(uint256(0)));
        assertEq(keccak256(built), keccak256(deployedInput(1, "MakoFunder")));
    }
}
