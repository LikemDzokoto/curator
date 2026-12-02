// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance} from "../src/libraries/MandateTypes.sol";
import {MandateIntentHarness} from "./utils/MandateIntentHarness.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockSafe} from "./utils/MockSafe.sol";

/// Signed rebalance intents (ticket 11): the EIP-712 digest, who may sign it, the nonce and the deadline.
/// Every expected digest below is built by hand in the test (keccak256 and abi.encode), never read from the hook.
contract MandateIntentTest is Test {
    uint160 constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );
    address constant HOOK_A = address(uint160(0x4444 << 144) | FLAGS);
    address constant HOOK_B = address(uint160(0x6666 << 144) | FLAGS);
    address constant MANAGER = address(0xBEEF);
    uint256 constant N = type(uint256).max - 432420386565659656852420866394968145598; // secp256k1 group order (public): 2^256 - 1 - (2^256 - n)

    uint256 constant CURATOR_KEY = 0xC0DE;
    uint256 constant OTHER_KEY = 0xBAD;
    address curator;
    MandateIntentHarness hook;

    event IntentConsumed(uint64 indexed nonce, bytes32 digest);

    function setUp() public {
        vm.chainId(31337);
        vm.warp(1_700_000_000);
        curator = vm.addr(CURATOR_KEY);
        hook = _deploy(HOOK_A, curator);
    }

    // ---- helpers ----

    function _deploy(address at, address curator_) internal returns (MandateIntentHarness h) {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curator = curator_;
        deployCodeTo("MandateIntentHarness.sol", MandateFixtures.constructorArgs(MANAGER, m, address(this)), at);
        h = MandateIntentHarness(at);
    }

    function _intent() internal view returns (Rebalance memory) {
        return Rebalance({
            fromSlot: 1,
            toSlot: 2,
            tickLower: -200000,
            tickUpper: -199000,
            moveBps: 2500,
            nonce: 0,
            deadline: uint64(block.timestamp + 1 hours)
        });
    }

    /// The digest, built by hand: domain separator (name "Mandate", version "1", chainId, verifyingContract) and
    /// struct hash, from the spec's type string.
    function _digest(address verifyingContract, Rebalance memory r) internal view returns (bytes32) {
        bytes32 domain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("Mandate"),
                keccak256("1"),
                block.chainid,
                verifyingContract
            )
        );
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "Rebalance(uint8 fromSlot,uint8 toSlot,int24 tickLower,int24 tickUpper,uint16 moveBps,uint64 nonce,uint64 deadline)"
                ),
                r.fromSlot,
                r.toSlot,
                r.tickLower,
                r.tickUpper,
                r.moveBps,
                r.nonce,
                r.deadline
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domain, structHash));
    }

    function _sign(uint256 key, address verifyingContract, Rebalance memory r) internal view returns (bytes memory) {
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(key, _digest(verifyingContract, r));
        return abi.encodePacked(rr, s, v);
    }

    function _signed() internal view returns (Rebalance memory r, bytes memory sig) {
        r = _intent();
        sig = _sign(CURATOR_KEY, address(hook), r);
    }

    // ---- the typed data ----

    function test_intent_typehashMatchesSpecString() public view {
        assertEq(
            hook.REBALANCE_TYPEHASH(),
            keccak256(
                bytes(
                    "Rebalance(uint8 fromSlot,uint8 toSlot,int24 tickLower,int24 tickUpper,uint16 moveBps,uint64 nonce,uint64 deadline)"
                )
            )
        );
    }

    function test_intent_domainIsMandateV1OnThisChainAndThisHook() public view {
        (bytes1 fields, string memory name, string memory version, uint256 chainId, address verifying,,) =
            hook.eip712Domain();
        assertEq(fields, hex"0f");
        assertEq(name, "Mandate");
        assertEq(version, "1");
        assertEq(chainId, 31337);
        assertEq(verifying, address(hook));
    }

    function test_U20_hashRebalanceMatchesTheDigestBuiltByHand() public view {
        Rebalance memory r = _intent();
        assertEq(hook.hashRebalance(r), _digest(address(hook), r));
    }

    function testFuzz_U20_hashRebalanceMatchesTheDigestBuiltByHand(
        uint8 from,
        uint8 to,
        int24 lo,
        int24 hi,
        uint16 bps,
        uint64 nonce,
        uint64 deadline
    ) public view {
        Rebalance memory r = Rebalance(from, to, lo, hi, bps, nonce, deadline);
        assertEq(hook.hashRebalance(r), _digest(address(hook), r));
    }

    function test_intent_digestChangesWithEveryField() public view {
        bytes32 base = hook.hashRebalance(_intent());
        for (uint256 f = 0; f < 7; f++) {
            assertTrue(hook.hashRebalance(_tamper(_intent(), f)) != base, "a field is not in the digest");
        }
    }

    function _tamper(Rebalance memory t, uint256 f) internal pure returns (Rebalance memory) {
        if (f == 0) t.fromSlot = 3;
        if (f == 1) t.toSlot = 3;
        if (f == 2) t.tickLower += 60;
        if (f == 3) t.tickUpper += 60;
        if (f == 4) t.moveBps += 1;
        if (f == 5) t.nonce += 1;
        if (f == 6) t.deadline += 1;
        return t;
    }

    // ---- accepted ----

    function test_U20_validEoaSignatureIsAccepted() public {
        (Rebalance memory r, bytes memory sig) = _signed();
        bytes32 digest = hook.verifyIntent(r, sig);
        assertEq(digest, _digest(address(hook), r));
        assertEq(hook.curatorNonce(), 1, "nonce consumed on success");
    }

    function test_U20_anyoneMayCarryTheCuratorsSignature() public {
        (Rebalance memory r, bytes memory sig) = _signed();
        vm.prank(address(0xE4EC));
        hook.verifyIntent(r, sig);
        assertEq(hook.curatorNonce(), 1);
    }

    function test_intent_successEmitsIntentConsumedAndNonceCountsUp() public {
        for (uint64 i = 0; i < 3; i++) {
            Rebalance memory r = _intent();
            r.nonce = i;
            bytes memory sig = _sign(CURATOR_KEY, address(hook), r);
            vm.expectEmit(true, false, false, true, address(hook));
            emit IntentConsumed(i, _digest(address(hook), r));
            hook.verifyIntent(r, sig);
            assertEq(hook.curatorNonce(), i + 1);
        }
    }

    function test_U21_validErc1271SignatureFromASafeCuratorIsAccepted() public {
        MockSafe safe = new MockSafe(vm.addr(OTHER_KEY));
        MandateIntentHarness h = _deploy(HOOK_B, address(safe));
        Rebalance memory r = _intent();
        h.verifyIntent(r, _sign(OTHER_KEY, address(h), r)); // the Safe's owner signs the hook's digest
        assertEq(h.curatorNonce(), 1);
    }

    function test_U22_erc1271CuratorRejectsAnotherOwnersSignature() public {
        MockSafe safe = new MockSafe(vm.addr(OTHER_KEY));
        MandateIntentHarness h = _deploy(HOOK_B, address(safe));
        Rebalance memory r = _intent();
        vm.expectRevert(MandateHook.BadSignature.selector);
        h.verifyIntent(r, _sign(CURATOR_KEY, address(h), r));
        assertEq(h.curatorNonce(), 0);
    }

    function test_U22_erc1271CuratorThatAnswersWrongOrRevertsIsRefused() public {
        MockSafe safe = new MockSafe(vm.addr(OTHER_KEY));
        MandateIntentHarness h = _deploy(HOOK_B, address(safe));
        Rebalance memory r = _intent();
        bytes memory sig = _sign(OTHER_KEY, address(h), r);
        safe.setMode(1);
        vm.expectRevert(MandateHook.BadSignature.selector);
        h.verifyIntent(r, sig);
        safe.setMode(2);
        vm.expectRevert(MandateHook.BadSignature.selector);
        h.verifyIntent(r, sig);
        assertEq(h.curatorNonce(), 0);
    }

    // ---- BadSignature ----

    function test_AC_3_5_wrongSignerRevertsBadSignatureAndConsumesNothing() public {
        Rebalance memory r = _intent();
        bytes memory sig = _sign(OTHER_KEY, address(hook), r);
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, sig);
        assertEq(hook.curatorNonce(), 0, "nonce untouched");
        // The curator's own signature over the same intent still works afterwards: nothing changed.
        hook.verifyIntent(r, _sign(CURATOR_KEY, address(hook), r));
    }

    function test_AC_3_8_changingTickLowerAfterSigningRevertsBadSignature() public {
        Rebalance memory r = _intent();
        r.tickLower = -200000;
        bytes memory sig = _sign(CURATOR_KEY, address(hook), r);
        r.tickLower = -199800; // the executor edits the signed intent
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, sig);
        assertEq(hook.curatorNonce(), 0);
    }

    function test_U23_eachTamperedFieldRevertsBadSignature() public {
        (Rebalance memory r, bytes memory sig) = _signed();
        for (uint256 f = 0; f < 7; f++) {
            Rebalance memory t = _tamper(_copy(r), f);
            vm.expectRevert(MandateHook.BadSignature.selector);
            hook.verifyIntent(t, sig);
        }
        assertEq(hook.curatorNonce(), 0);
    }

    function _copy(Rebalance memory r) internal pure returns (Rebalance memory) {
        return Rebalance(r.fromSlot, r.toSlot, r.tickLower, r.tickUpper, r.moveBps, r.nonce, r.deadline);
    }

    function test_intent_signatureFromAnotherChainIsRefused() public {
        (Rebalance memory r, bytes memory sig) = _signed(); // signed on chain 31337
        vm.chainId(1);
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, sig);
        // Signed for chain 1, it works on chain 1: the domain follows block.chainid.
        hook.verifyIntent(r, _sign(CURATOR_KEY, address(hook), r));
    }

    function test_intent_signatureForAnotherHookIsRefused() public {
        MandateIntentHarness other = _deploy(HOOK_B, curator); // same curator, same mandate, other address
        Rebalance memory r = _intent();
        bytes memory sigForA = _sign(CURATOR_KEY, address(hook), r);
        assertTrue(hook.hashRebalance(r) != other.hashRebalance(r), "digests differ per deployment");
        vm.expectRevert(MandateHook.BadSignature.selector);
        other.verifyIntent(r, sigForA);
        assertEq(other.curatorNonce(), 0);
        hook.verifyIntent(r, sigForA); // and it still works on A
    }

    function test_intent_malleableHighSSignatureIsRefused() public {
        Rebalance memory r = _intent();
        bytes32 digest = _digest(address(hook), r);
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(CURATOR_KEY, digest);
        bytes32 sHigh = bytes32(N - uint256(s));
        uint8 vFlipped = v == 27 ? 28 : 27;
        // (r, N - s, flipped v) recovers to the same signer on a naive ecrecover. OpenZeppelin refuses it.
        assertEq(ecrecover(digest, vFlipped, rr, sHigh), curator, "the twin is a real signature");
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, abi.encodePacked(rr, sHigh, vFlipped));
        assertEq(hook.curatorNonce(), 0);
    }

    function test_intent_garbageSignaturesAreRefused() public {
        Rebalance memory r = _intent();
        // r = s = 0: ecrecover returns the zero address, which is never the curator.
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, abi.encodePacked(bytes32(0), bytes32(0), uint8(27)));
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, "");
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, hex"1234");
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, abi.encodePacked(bytes32(uint256(1)), bytes32(uint256(1)), uint8(29)));
        assertEq(hook.curatorNonce(), 0);
    }

    function testFuzz_intent_onlyTheCuratorKeyAuthorises(
        uint256 key,
        uint8 from,
        uint8 to,
        int24 lo,
        int24 hi,
        uint16 bps,
        uint64 deadline
    ) public {
        key = bound(key, 1, N - 1);
        vm.assume(key != CURATOR_KEY);
        deadline = uint64(bound(deadline, block.timestamp, type(uint64).max));
        Rebalance memory r = Rebalance(from, to, lo, hi, bps, 0, deadline);
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, _sign(key, address(hook), r));
        assertEq(hook.curatorNonce(), 0);
    }

    // ---- BadNonce ----

    function test_AC_3_7_replayingAnExecutedIntentRevertsBadNonce() public {
        (Rebalance memory r, bytes memory sig) = _signed(); // nonce 0
        hook.verifyIntent(r, sig);
        vm.expectRevert(MandateHook.BadNonce.selector);
        hook.verifyIntent(r, sig);
        assertEq(hook.curatorNonce(), 1, "the replay changed nothing");
    }

    function test_U22_aFutureOrSkippedNonceRevertsBadNonce() public {
        Rebalance memory r = _intent();
        r.nonce = 1; // validly signed by the curator, but 0 is next
        bytes memory sig = _sign(CURATOR_KEY, address(hook), r);
        vm.expectRevert(MandateHook.BadNonce.selector);
        hook.verifyIntent(r, sig);
        r.nonce = type(uint64).max;
        sig = _sign(CURATOR_KEY, address(hook), r);
        vm.expectRevert(MandateHook.BadNonce.selector);
        hook.verifyIntent(r, sig);
        assertEq(hook.curatorNonce(), 0);
    }

    function test_intent_anOldNonceCannotBeReusedAfterLaterOnes() public {
        (Rebalance memory r0, bytes memory sig0) = _signed();
        hook.verifyIntent(r0, sig0);
        Rebalance memory r1 = _intent();
        r1.nonce = 1;
        hook.verifyIntent(r1, _sign(CURATOR_KEY, address(hook), r1));
        vm.expectRevert(MandateHook.BadNonce.selector);
        hook.verifyIntent(r0, sig0);
        assertEq(hook.curatorNonce(), 2);
    }

    // ---- Expired ----

    function test_AC_3_6_oneSecondAfterTheDeadlineRevertsExpired() public {
        Rebalance memory r = _intent();
        r.deadline = uint64(block.timestamp + 100);
        bytes memory sig = _sign(CURATOR_KEY, address(hook), r);
        vm.warp(r.deadline + 1);
        vm.expectRevert(MandateHook.Expired.selector);
        hook.verifyIntent(r, sig);
        assertEq(hook.curatorNonce(), 0, "nonce not consumed by an expired intent");
        vm.warp(r.deadline); // the same intent is fine at the deadline
        hook.verifyIntent(r, sig);
    }

    function test_U23_deadlineEqualToNowIsStillValid() public {
        Rebalance memory r = _intent();
        r.deadline = uint64(block.timestamp);
        hook.verifyIntent(r, _sign(CURATOR_KEY, address(hook), r));
        assertEq(hook.curatorNonce(), 1);
    }

    function test_U23_deadlineInThePastRevertsExpired() public {
        Rebalance memory r = _intent();
        r.deadline = uint64(block.timestamp - 1);
        bytes memory sig = _sign(CURATOR_KEY, address(hook), r);
        vm.expectRevert(MandateHook.Expired.selector);
        hook.verifyIntent(r, sig);
    }

    // ---- order of checks (spec 6.2 step 1: signature, nonce, deadline) ----

    function test_intent_signatureIsCheckedBeforeNonceAndDeadline() public {
        Rebalance memory r = _intent();
        r.nonce = 9;
        r.deadline = uint64(block.timestamp - 1);
        bytes memory sig = _sign(OTHER_KEY, address(hook), r);
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.verifyIntent(r, sig);
    }

    function test_intent_nonceIsCheckedBeforeDeadline() public {
        Rebalance memory r = _intent();
        r.nonce = 9;
        r.deadline = uint64(block.timestamp - 1);
        bytes memory sig = _sign(CURATOR_KEY, address(hook), r);
        vm.expectRevert(MandateHook.BadNonce.selector);
        hook.verifyIntent(r, sig);
    }
}
