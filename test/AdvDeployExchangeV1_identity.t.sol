// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DeployExchangeV1} from "../script/DeployExchangeV1.s.sol";
import {MakoOutcomeExchangeV1} from "../src/MakoOutcomeExchangeV1.sol";
import {MakoFunder} from "../src/MakoFunder.sol";

contract IdHarness is DeployExchangeV1 {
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

/// Forwards every call to the real exchange, so every getter answers like a fresh exchange.
contract Fwd {
    address public immutable T;

    constructor(address t) {
        T = t;
    }

    fallback() external payable {
        (bool ok, bytes memory r) = T.call(msg.data);
        assembly {
            if iszero(ok) { revert(add(r, 32), mload(r)) }
            return(add(r, 32), mload(r))
        }
    }
}

contract AdvDeployExchangeV1IdentityTest is Test {
    IdHarness h;
    address constant ADMIN = address(0xA11CE);

    function setUp() public {
        vm.chainId(10143);
        vm.etch(0x534b2f3A21130d7a60830c2Df862319e593943A3, hex"00");
        h = new IdHarness();
        h.set(ADMIN);
    }

    function test_verify_refusesAnotherBuild_flippedByte() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        bytes memory c = address(x).code;
        c[c.length / 2] = bytes1(uint8(c[c.length / 2]) ^ 0x01);
        vm.etch(address(x), c);
        vm.expectPartialRevert(DeployExchangeV1.WrongRuntimeCode.selector);
        h.verifyDeployment(x, f);
    }

    function test_verify_refusesAnotherBuild_funderFlippedByte() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        bytes memory c = address(f).code;
        c[c.length / 2] = bytes1(uint8(c[c.length / 2]) ^ 0x01);
        vm.etch(address(f), c);
        vm.expectPartialRevert(DeployExchangeV1.WrongRuntimeCode.selector);
        h.verifyDeployment(x, f);
    }

    function test_verify_refusesSwapped() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        vm.expectRevert();
        h.verifyDeployment(MakoOutcomeExchangeV1(address(f)), MakoFunder(payable(address(x))));
    }

    function test_verify_refusesAProxy() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        Fwd p = new Fwd(address(x));
        vm.expectPartialRevert(DeployExchangeV1.WrongRuntimeCode.selector);
        h.verifyDeployment(MakoOutcomeExchangeV1(address(p)), f);
    }

    function test_verify_refusesAProxyFunder() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        Fwd p = new Fwd(address(f));
        vm.expectPartialRevert(DeployExchangeV1.WrongRuntimeCode.selector);
        h.verifyDeployment(x, MakoFunder(payable(address(p))));
    }

    /// Same code, deployed by the admin but at a different chain id baked into the domain cache.
    function test_verify_refusesExchangeBuiltOnAnotherChain() public {
        // The pair first: run() now requires a fresh admin key, and building `other` from ADMIN uses its nonce.
        (, MakoFunder f) = h.run();
        address usdc = h.USDC();
        vm.chainId(1);
        vm.prank(ADMIN);
        MakoOutcomeExchangeV1 other = new MakoOutcomeExchangeV1(usdc, ADMIN);
        vm.chainId(10143);
        vm.expectPartialRevert(DeployExchangeV1.WrongRuntimeCode.selector);
        h.verifyDeployment(other, f);
    }

    /// A pass leaves nothing behind that changes the next outcome, and does not alter the checked contracts.
    function test_verify_isRepeatableAndLeavesCodeAlone() public {
        (MakoOutcomeExchangeV1 x, MakoFunder f) = h.run();
        bytes32 xh = address(x).codehash;
        bytes32 fh = address(f).codehash;
        h.verifyDeployment(x, f);
        assertEq(address(x).codehash, xh);
        assertEq(address(f).codehash, fh);
        // a bad pair after a good one still fails
        vm.prank(address(0xBAD));
        MakoOutcomeExchangeV1 bad = new MakoOutcomeExchangeV1(h.USDC(), ADMIN);
        vm.expectRevert();
        h.verifyDeployment(bad, f);
        h.verifyDeployment(x, f);
    }

    /// Both slots the same address: must fail.
    function test_verify_refusesSameAddressTwice() public {
        (MakoOutcomeExchangeV1 x,) = h.run();
        vm.expectRevert();
        h.verifyDeployment(x, MakoFunder(payable(address(x))));
    }
}
