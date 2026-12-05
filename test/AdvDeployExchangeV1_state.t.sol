// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DeployExchangeV1} from "../script/DeployExchangeV1.s.sol";
import {MakoOutcomeExchangeV1} from "../src/MakoOutcomeExchangeV1.sol";
import {MakoFunder} from "../src/MakoFunder.sol";

contract AdvHarness is DeployExchangeV1 {
    address public adminIn;
    bytes32 public usdcHash;

    function set(address a) external {
        adminIn = a;
        usdcHash = USDC.codehash;
    }

    function readAdmin() public view override returns (address) {
        return adminIn;
    }

    function expectedUsdcCodeHash() public view override returns (bytes32) {
        return usdcHash;
    }
}

/// Spec rules 4 and 6: verifyDeployment must FAIL for another configuration. Code identity covers code only, and the
/// read-backs cover a fixed list of getters, so state outside that list is not checked.
contract AdvDeployExchangeV1StateTest is Test {
    AdvHarness h;
    address constant ADMIN = address(0xA11CE);

    function setUp() public {
        vm.chainId(10143);
        vm.etch(0x534b2f3A21130d7a60830c2Df862319e593943A3, hex"00");
        h = new AdvHarness();
        h.set(ADMIN);
    }

    /// Rule 4: "No exchange operator is enabled." A pair with an enabled operator must not pass.
    function test_verify_refusesAnEnabledOperator() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        vm.broadcast(ADMIN); // an admin transaction: on chain it moves the admin's nonce, which prank does not
        x.setOperator(address(0xBEEF), true);
        vm.expectPartialRevert(DeployExchangeV1.ReadBackMismatch.selector);
        h.verifyDeployment(x, f);
    }

    /// Rule 4: "no key listed". A funder with a listed key (zero balance, recipient cleared by retiring a newer key)
    /// must not pass.
    function test_verify_refusesAFunderWithAListedKey() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        vm.startBroadcast(ADMIN);
        f.addKey(address(0x1111));
        f.addKey(address(0x2222));
        f.retireKey(address(0x2222));
        vm.stopBroadcast();
        assertEq(f.keys().length, 1);
        assertTrue(f.listed(address(0x1111)));
        vm.expectPartialRevert(DeployExchangeV1.ReadBackMismatch.selector);
        h.verifyDeployment(x, f);
    }

    /// Owner decision 2026-12-05 (Codex EXCHANGE_DEPLOY R1 F2): "fresh" covers privileged settings only. A user acting on
    /// their own account (here, raising their own nonce) changes no privileged setting, so the check still passes: this
    /// pins the accepted scope, so it is not widened or narrowed by accident.
    function test_verify_userActionsAreOutsideFreshness() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        vm.prank(address(0xBEEF));
        x.incrementNonce();
        assertEq(x.nonces(address(0xBEEF)), 1);
        h.verifyDeployment(x, f);
    }

    /// Rule 4: fresh funder. A funder whose key list was used (a retired key can never be re-listed) is not fresh.
    function test_verify_refusesAFunderWithUsedKeyHistory() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        vm.startBroadcast(ADMIN);
        f.addKey(address(0x1111));
        f.retireKey(address(0x1111));
        vm.stopBroadcast();
        assertTrue(f.used(address(0x1111)));
        vm.expectPartialRevert(DeployExchangeV1.ReadBackMismatch.selector);
        h.verifyDeployment(x, f);
    }
}
