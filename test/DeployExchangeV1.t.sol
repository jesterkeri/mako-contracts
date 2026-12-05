// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DeployExchangeV1} from "../script/DeployExchangeV1.s.sol";
import {MakoOutcomeExchangeV1} from "../src/MakoOutcomeExchangeV1.sol";
import {MakoFunder} from "../src/MakoFunder.sol";

/// The deploy script with a supplied admin and a stand-in token, on a local chain with Monad's chain id.
contract Harness is DeployExchangeV1 {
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

contract DeployExchangeV1Test is Test {
    Harness h;
    address constant ADMIN = address(0xA11CE);

    function setUp() public {
        vm.chainId(10143);
        vm.etch(0x534b2f3A21130d7a60830c2Df862319e593943A3, hex"00");
        h = new Harness();
        h.set(ADMIN);
    }

    function _deploy() internal returns (MakoOutcomeExchangeV1 x, MakoFunder f) {
        (x, f) = h.run();
    }

    function test_run_deploysBothConfiguredAsDecided() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = _deploy();
        assertEq(x.admin(), ADMIN);
        assertEq(x.resolver(), ADMIN);
        assertEq(x.TREASURY(), ADMIN);
        assertEq(address(x.USDC()), h.USDC());
        assertFalse(x.isOperator(ADMIN));
        assertEq(f.owner(), ADMIN);
        assertEq(f.cap(), 0);
    }

    function test_verifyDeployment_passesOnTheDeployedPair() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = _deploy();
        bytes32 before = address(x).codehash;
        (bytes32 xh, bytes32 fh) = h.verifyDeployment(x, f);
        assertEq(xh, before);
        assertEq(fh, address(f).codehash);
    }

    function test_run_refusesAKeyThatHasSentBefore() public {
        vm.setNonce(ADMIN, 1);
        vm.expectRevert(abi.encodeWithSelector(DeployExchangeV1.ReadBackMismatch.selector, "admin key is not fresh"));
        h.run();
    }

    function test_verify_refusesAnyLaterAdminTransaction() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = _deploy();
        vm.setNonce(ADMIN, 3);
        vm.expectRevert(
            abi.encodeWithSelector(DeployExchangeV1.ReadBackMismatch.selector, "admin sent other transactions")
        );
        h.verifyDeployment(x, f);
    }

    function test_refusesAnotherChain() public {
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(DeployExchangeV1.WrongChain.selector, uint256(1)));
        h.run();
    }

    function test_refusesAnotherToken() public {
        vm.etch(h.USDC(), hex"01");
        vm.expectPartialRevert(DeployExchangeV1.WrongUsdcCode.selector);
        h.run();
    }

    function test_checksummed_refusesLowercaseAndTypos() public {
        assertEq(h.checksummed("0x534b2f3A21130d7a60830c2Df862319e593943A3"), h.USDC());
        vm.expectPartialRevert(DeployExchangeV1.NotChecksummed.selector);
        h.checksummed("0x534b2f3a21130d7a60830c2df862319e593943a3");
        vm.expectPartialRevert(DeployExchangeV1.NotChecksummed.selector);
        h.checksummed("0x534B2f3A21130d7a60830c2Df862319e593943A3");
    }

    /// An exchange whose TREASURY is not the admin is refused (the owner chose treasury = admin).
    function test_verify_refusesAnotherTreasury() public {
        (, MakoFunder f) = _deploy();
        address usdc = h.USDC(); // read first: a call here would consume the prank
        vm.prank(ADMIN);
        MakoOutcomeExchangeV1 other = new MakoOutcomeExchangeV1(usdc, address(0xBEEF));
        vm.expectRevert(abi.encodeWithSelector(DeployExchangeV1.ReadBackMismatch.selector, "TREASURY"));
        h.verifyDeployment(other, f);
    }

    /// An exchange deployed by another key has another admin and resolver.
    function test_verify_refusesAnotherDeployer() public {
        (, MakoFunder f) = _deploy();
        address usdc = h.USDC(); // read first: a call here would consume the prank
        vm.prank(address(0xBAD));
        MakoOutcomeExchangeV1 other = new MakoOutcomeExchangeV1(usdc, ADMIN);
        vm.expectRevert(abi.encodeWithSelector(DeployExchangeV1.ReadBackMismatch.selector, "admin"));
        h.verifyDeployment(other, f);
    }

    /// A funder with a cap above 0 is refused (cap 0 until Q9).
    function test_verify_refusesAFunderWithACap() public {
        (MakoOutcomeExchangeV1 x,) = _deploy();
        vm.prank(ADMIN);
        MakoFunder capped = new MakoFunder(1 ether);
        vm.expectRevert(abi.encodeWithSelector(DeployExchangeV1.ReadBackMismatch.selector, "funder cap"));
        h.verifyDeployment(x, capped);
    }

    /// A look-alike that answers every getter but carries other code is refused by code identity.
    function test_verify_refusesALookAlike() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = _deploy();
        LookAlike fake = new LookAlike(ADMIN, h.USDC());
        vm.expectPartialRevert(DeployExchangeV1.WrongRuntimeCode.selector);
        h.verifyDeployment(MakoOutcomeExchangeV1(address(fake)), f);
        // Control: the real pair still passes.
        h.verifyDeployment(x, f);
    }
}

/// Answers every getter checkExchange reads, exactly as a fresh exchange would.
contract LookAlike {
    address public admin;
    address public resolver;
    address public TREASURY;
    address public USDC;
    address public pendingAdmin;
    bool public paused;
    uint256 public marketCount;
    uint256 public treasuryBalance;

    constructor(address a, address usdc) {
        admin = a;
        resolver = a;
        TREASURY = a;
        USDC = usdc;
    }

    function isOperator(address) external pure returns (bool) {
        return false;
    }
}
