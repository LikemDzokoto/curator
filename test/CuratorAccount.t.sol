// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance} from "../src/libraries/MandateTypes.sol";
import {CuratorAccount} from "../script/curator/CuratorAccount.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";

/// CuratorAccount as the curator of the real MandateHook.
contract CuratorAccountTest is HookedPoolBase {
    uint256 constant SIGNER_KEY = 0xC0DE;
    uint256 constant OTHER_KEY = 0xBAD;
    address constant KEEPER = address(0x1EE9);
    address constant OPERATOR = address(0x09E4);

    CuratorAccount account;
    uint256 shares;

    function setUp() public {
        vm.warp(1_700_000_000);
        vm.roll(100);
        _setUpHook();
        account = new CuratorAccount(vm.addr(SIGNER_KEY), KEEPER, OPERATOR);
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curator = address(account);
        deployCodeTo("MandateHook.sol", MandateFixtures.constructorArgs(address(manager), m, address(this)), HOOK);
        _bindAt(SQRT_PRICE_1_1);
        shares = _seedDeposit(100e18);
    }

    function _intent() internal view returns (Rebalance memory) {
        return Rebalance(255, 1, -300, 300, 2000, hook.curatorNonce(), uint64(block.timestamp + 120));
    }

    function _sign(uint256 key, Rebalance memory r) internal view returns (bytes memory) {
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(key, hook.hashRebalance(r));
        return abi.encodePacked(rr, s, v);
    }

    function test_signersIntentExecutes() public {
        Rebalance memory r = _intent();
        hook.executeRebalance(r, _sign(SIGNER_KEY, r));
        assertEq(hook.curatorNonce(), 1);
    }

    function test_anotherKeyIsRefused() public {
        Rebalance memory r = _intent();
        bytes memory sig = _sign(OTHER_KEY, r);
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.executeRebalance(r, sig);
    }

    function test_onlyKeeperOrOperatorRevokes() public {
        address[2] memory others = [vm.addr(SIGNER_KEY), address(this)];
        for (uint256 i = 0; i < others.length; i++) {
            vm.prank(others[i]);
            vm.expectRevert(CuratorAccount.NotAllowed.selector);
            account.revoke("no");
        }
        vm.prank(OPERATOR);
        account.revoke("operator");
        assertTrue(account.revoked());
    }

    function test_revocationIsPermanent() public {
        vm.prank(KEEPER);
        account.revoke("3 verified breaks");
        vm.prank(KEEPER);
        vm.expectRevert(CuratorAccount.AlreadyRevoked.selector);
        account.revoke("again");
        assertTrue(account.revoked());
    }

    function test_afterRevocationIntentsAreRefusedAndWithdrawStillWorks() public {
        Rebalance memory first = _intent();
        hook.executeRebalance(first, _sign(SIGNER_KEY, first));
        vm.warp(block.timestamp + 2 hours);
        vm.roll(block.number + 1);

        vm.prank(KEEPER);
        account.revoke("3 verified breaks");

        Rebalance memory r = _intent();
        bytes memory sig = _sign(SIGNER_KEY, r);
        vm.expectRevert(MandateHook.BadSignature.selector);
        hook.executeRebalance(r, sig);
        assertEq(hook.curatorNonce(), 1);

        (uint256 out0, uint256 out1) = hook.withdraw(shares / 2, 0, 0, address(this));
        assertGt(out0 + out1, 0);
    }
}
