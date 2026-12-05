// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {MakoOutcomeExchangeV1} from "../src/MakoOutcomeExchangeV1.sol";
import {MakoFunder} from "../src/MakoFunder.sol";

/// @title  DeployExchangeV1: deploy MakoOutcomeExchangeV1 and MakoFunder to Monad testnet (OFFCHAIN_MATCHING_PLAN
///         slices 1 and 2a), with the owner's decisions of 2026-12-05.
///
/// @notice Owner decisions this script enforces:
///           - one fresh testnet-only key, `EXCHANGE_ADMIN`, sends both deployments, so it becomes the exchange's admin
///             and resolver (the constructor takes msg.sender) and the funder's owner;
///           - the exchange's TREASURY is that same address (immutable, no setter);
///           - the funder's cap is 0, so no top-up is possible until plan Q9 is decided (`setCap` later);
///           - no operator is enabled, so nothing can settle until the matcher's own gates pass.
///
///         Before broadcasting, it refuses on: another chain than 10143; a USDC whose runtime code hash is not the
///         pinned one (the token live V4 and Rounds use); an `EXCHANGE_ADMIN` that is not exact EIP-55. `forge script`
///         simulates all of `run()` before it sends anything, so the read-backs after the deploy also stop a bad
///         deployment before any transaction is sent. `vm.startBroadcast(admin)` makes forge refuse a wallet whose
///         address is not `EXCHANGE_ADMIN`.
///
///         The script never reads a private key:
///
///           EXCHANGE_ADMIN=0x... forge script script/DeployExchangeV1.s.sol --network monad \
///             --rpc-url monad_testnet --account <keystore>          (dry run; add --broadcast only on Joshua's go)
///
///         After both transactions have landed, from the same commit, read-only:
///
///           EXCHANGE_ADMIN=0x... forge script script/DeployExchangeV1.s.sol --network monad --rpc-url monad_testnet \
///             --sig "verifyDeployment(address,address)" <exchange> <funder>
///
///         It re-runs every read-back against the chain and requires each contract's runtime code to be exactly this
///         build's for these inputs at that address (immutables included), then prints the exchange's runtime code
///         hash for the app's release record.
///
///         "Fresh" means NO PRIVILEGED SETTING HAS CHANGED since deployment (owner decision 2026-12-05, after Codex
///         EXCHANGE_DEPLOY R1 F2): operators, resolver, admin hand-over, pause, the funder's keys and cap. Only the admin
///         can change those, so the admin's history (exactly the two CREATEs) proves it. Anything any user may do on a live
///         exchange (deposit, cancel their own orders, raise their own nonce, register their own order signer, send MON
///         to the funder) is by design and outside this check. The deploy receipt itself (status, contract address, block) is proven
///         by the app's `pnpm verify:exchange-release`.
contract DeployExchangeV1 is Script {
    uint256 public constant MONAD_TESTNET = 10143;

    /// The USDC live V4 and Rounds use (DeployRoundsV1, SPEC §4, read 2026-09-16).
    address public constant USDC = 0x534b2f3A21130d7a60830c2Df862319e593943A3;
    bytes32 public constant USDC_CODEHASH = 0x96215e6049ed615cdc22fea7701e85458a8e51a2df3e7d45e8f9fa1d521b5a78;

    error WrongChain(uint256 chainId);
    error WrongUsdcCode(bytes32 found);
    error NotChecksummed(string input);
    error ZeroAdmin();
    error ReadBackMismatch(string field);
    error WrongRuntimeCode(string which, bytes32 found, bytes32 expected);

    /// An address exactly as EIP-55 writes it, surrounding spaces aside. All-lowercase is refused too: it carries no
    /// checksum, so it cannot catch a typo in the immutable TREASURY.
    function checksummed(string memory raw) public pure returns (address a) {
        string memory t = vm.trim(raw);
        a = vm.parseAddress(t);
        if (keccak256(bytes(t)) != keccak256(bytes(vm.toString(a)))) revert NotChecksummed(t);
    }

    /// Virtual so tests can supply the admin without `vm.setEnv`, which is process-wide.
    function readAdmin() public view virtual returns (address admin) {
        admin = checksummed(vm.envString("EXCHANGE_ADMIN"));
        if (admin == address(0)) revert ZeroAdmin();
    }

    /// Virtual so tests can stand in a token on a local chain.
    function expectedUsdcCodeHash() public view virtual returns (bytes32) {
        return USDC_CODEHASH;
    }

    function checkChain() public view {
        if (block.chainid != MONAD_TESTNET) revert WrongChain(block.chainid);
        if (USDC.codehash != expectedUsdcCodeHash()) revert WrongUsdcCode(USDC.codehash);
    }

    /// Every value the constructor sets, and the state a fresh exchange must have: no market, no fee balance, not
    /// paused, no pending admin, and the admin not an operator.
    function checkExchange(MakoOutcomeExchangeV1 x, address admin) public view {
        if (address(x).code.length == 0) revert ReadBackMismatch("exchange code");
        if (address(x.USDC()) != USDC) revert ReadBackMismatch("USDC");
        if (x.TREASURY() != admin) revert ReadBackMismatch("TREASURY");
        if (x.admin() != admin) revert ReadBackMismatch("admin");
        if (x.pendingAdmin() != address(0)) revert ReadBackMismatch("pendingAdmin");
        if (x.resolver() != admin) revert ReadBackMismatch("resolver");
        if (x.paused()) revert ReadBackMismatch("paused");
        if (x.marketCount() != 0) revert ReadBackMismatch("marketCount");
        if (x.treasuryBalance() != 0) revert ReadBackMismatch("treasuryBalance");
        if (x.isOperator(admin)) revert ReadBackMismatch("isOperator(admin)");
    }

    /// The funder: owned by the admin, cap 0, no key listed, not closed.
    function checkFunder(MakoFunder f, address admin) public view {
        if (address(f).code.length == 0) revert ReadBackMismatch("funder code");
        if (f.owner() != admin) revert ReadBackMismatch("funder owner");
        if (f.cap() != 0) revert ReadBackMismatch("funder cap");
        if (f.recipient() != address(0)) revert ReadBackMismatch("funder recipient");
        if (f.keys().length != 0) revert ReadBackMismatch("funder keys");
        if (f.lastTopUpBlock() != 0) revert ReadBackMismatch("funder lastTopUpBlock");
        if (f.closed()) revert ReadBackMismatch("funder closed");
    }

    /// The admin's history: the exchange and the funder are the addresses its first two transactions created, and it
    /// has sent nothing since. Only the admin can enable an operator, add or retire a funder key, set the cap, pause
    /// or hand over a role, so this proves the pair is still fresh where getters cannot (an operator is a mapping
    /// entry for any address; adversary on 2ca4408: an enabled operator and a listed funder key both passed).
    /// `adminNonce` is read by the caller before any `vm.prank`: in `forge script` a pranked call from the admin raises
    /// its simulated nonce (in `forge test` it does not), so reading it after the reference builds gives 4, not 2.
    function checkHistory(MakoOutcomeExchangeV1 x, MakoFunder f, address admin, uint256 adminNonce) public view {
        if (address(x) != vm.computeCreateAddress(admin, 0)) {
            revert ReadBackMismatch("exchange is not the admin's first deployment");
        }
        if (address(f) != vm.computeCreateAddress(admin, 1)) {
            revert ReadBackMismatch("funder is not the admin's second deployment");
        }
        if (adminNonce != 2) revert ReadBackMismatch("admin sent other transactions");
    }

    function run() external returns (MakoOutcomeExchangeV1 x, MakoFunder f) {
        address admin = readAdmin();
        checkChain();
        // A fresh key (owner decision): its first two transactions are the two deployments, as checkHistory requires.
        if (vm.getNonce(admin) != 0) revert ReadBackMismatch("admin key is not fresh");
        vm.startBroadcast(admin);
        x = new MakoOutcomeExchangeV1(USDC, admin);
        f = new MakoFunder(0);
        vm.stopBroadcast();
        checkExchange(x, admin);
        checkFunder(f, admin);
        checkHistory(x, f, admin, vm.getNonce(admin));
        console.log("MakoOutcomeExchangeV1 (simulated or sent):", address(x));
        console.log("MakoFunder (simulated or sent):", address(f));
        console.log("After both land, run verifyDeployment(address,address) against the chain.");
    }

    /// Read-only after the deployment: every read-back again, then code identity. Each contract's immutables
    /// (the exchange's USDC, TREASURY and EIP-712 domain cache, which holds its own address and the chain id; the
    /// funder's owner) are part of its runtime code, so a reference is built AT the deployed address, by its
    /// constructor run with the deployer as sender, and the two code hashes compared. This runs only in forge's
    /// local simulation; nothing is sent.
    function verifyDeployment(MakoOutcomeExchangeV1 x, MakoFunder f) external returns (bytes32 xHash, bytes32 fHash) {
        address admin = readAdmin();
        uint256 adminNonce = vm.getNonce(admin); // before referenceCodeHash's pranks, see checkHistory
        checkChain();
        checkExchange(x, admin);
        checkFunder(f, admin);
        xHash = address(x).codehash;
        fHash = address(f).codehash;
        bytes32 xRef = referenceCodeHash(
            "MakoOutcomeExchangeV1.sol:MakoOutcomeExchangeV1", abi.encode(USDC, admin), address(x), admin
        );
        if (xHash != xRef) revert WrongRuntimeCode("exchange", xHash, xRef);
        bytes32 fRef = referenceCodeHash("MakoFunder.sol:MakoFunder", abi.encode(uint256(0)), address(f), admin);
        if (fHash != fRef) revert WrongRuntimeCode("funder", fHash, fRef);
        checkHistory(x, f, admin, adminNonce);
        console.log("PASS: both contracts are this build, configured as decided.");
        console.log("exchange runtimeCodeHash:");
        console.logBytes32(xHash);
        console.log("funder runtimeCodeHash:");
        console.logBytes32(fHash);
    }

    /// The runtime code this build's constructor leaves at `at` when `sender` deploys it with `args`.
    function referenceCodeHash(string memory artifact, bytes memory args, address at, address sender)
        public
        returns (bytes32)
    {
        vm.etch(at, abi.encodePacked(vm.getCode(artifact), args));
        vm.prank(sender);
        (bool ok, bytes memory runtime) = at.call("");
        if (!ok) revert ReadBackMismatch("reference constructor");
        vm.etch(at, runtime);
        return keccak256(runtime);
    }
}
