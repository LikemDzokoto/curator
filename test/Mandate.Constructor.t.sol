// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {Mandate} from "../src/libraries/MandateTypes.sol";
import {MandateValidation} from "../src/libraries/MandateValidation.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";

contract MandateConstructorTest is Test {
    address constant POOL_MANAGER = address(0xBEEF);
    // Hook address bits 0x28A0 (before initialize, add liquidity, swap, donate).
    address constant HOOK = address(uint160(0x28A0));

    function _deploy(Mandate memory m) internal returns (MandateHook) {
        deployCodeTo(
            "MandateHook.sol", MandateFixtures.constructorArgs(POOL_MANAGER, m, MandateFixtures.INITIALIZER), HOOK
        );
        return MandateHook(HOOK);
    }

    // The hook constructor runs MandateValidation.validate; calling it through this external hop
    // asserts the exact reason (deployCodeTo hides constructor revert data).
    function validateExternal(Mandate memory m) external pure {
        MandateValidation.validate(m);
    }

    function _expectRevertOnDeploy(Mandate memory m, bytes4 selector) internal {
        vm.expectRevert(selector);
        this.validateExternal(m);
    }

    function test_constructor_hookDeployRevertsOnInvalidMandate() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curator = address(0);
        vm.expectRevert();
        this.deployExternal(m);
    }

    function deployExternal(Mandate memory m) external {
        _deploy(m);
    }

    // ---- mandate() and MandateSet ----

    function test_mandate_returnsEveryField() public {
        Mandate memory want = MandateFixtures.defaultMandate();
        Mandate memory got = _deploy(want).mandate();
        assertEq(got.curator, want.curator);
        assertEq(got.tickSpacing, want.tickSpacing);
        assertEq(got.floorBps, want.floorBps);
        assertEq(got.maxTickShift, want.maxTickShift);
        assertEq(got.minWidth, want.minWidth);
        assertEq(got.maxWidth, want.maxWidth);
        assertEq(got.maxMoveBpsPerEpoch, want.maxMoveBpsPerEpoch);
        assertEq(got.maxRebalancesPerEpoch, want.maxRebalancesPerEpoch);
        assertEq(got.minRebalanceInterval, want.minRebalanceInterval);
        assertEq(got.epochLength, want.epochLength);
        assertEq(got.curatorTimeout, want.curatorTimeout);
        assertEq(got.priceBandTicks, want.priceBandTicks);
        assertEq(got.oracle, want.oracle);
        assertEq(got.oracleInverted, want.oracleInverted);
        assertEq(got.oracleMaxAge, want.oracleMaxAge);
        assertEq(got.perfFeeBps, want.perfFeeBps);
        assertEq(got.receiptWindow, want.receiptWindow);
        assertEq(abi.encode(got), abi.encode(want));
    }

    function test_mandate_returnsOracleInvertedTrue() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.oracleInverted = true;
        assertTrue(_deploy(m).mandate().oracleInverted);
    }

    function testFuzz_mandate_roundTrips(uint16 floorBps, uint16 perfFeeBps, uint32 a, uint32 b, uint8 n, bool inv)
        public
    {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.floorBps = uint16(bound(floorBps, 0, 10_000));
        m.perfFeeBps = uint16(bound(perfFeeBps, 0, 5_000));
        m.maxRebalancesPerEpoch = uint8(bound(n, 1, 255));
        m.epochLength = uint32(bound(a, 1, type(uint32).max));
        m.oracleMaxAge = uint32(bound(b, 1, type(uint32).max));
        m.oracleInverted = inv;
        assertEq(abi.encode(_deploy(m).mandate()), abi.encode(m));
    }

    function test_mandate_setEventEmittedOnceAtConstruction() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        vm.recordLogs();
        _deploy(m);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 seen;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == MandateHook.MandateSet.selector) {
                seen++;
                assertEq(logs[i].emitter, HOOK);
                assertEq(logs[i].data, abi.encode(m));
            }
        }
        assertEq(seen, 1);
    }

    function test_mandate_readEmitsNothing() public {
        MandateHook h = _deploy(MandateFixtures.defaultMandate());
        vm.recordLogs();
        h.mandate();
        assertEq(vm.getRecordedLogs().length, 0);
    }

    // ---- one revert test per constructor rule ----

    function test_constructor_revertsWhenFloorBpsAbove10000() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.floorBps = 10_001;
        _expectRevertOnDeploy(m, MandateValidation.FloorBpsTooHigh.selector);
    }

    function test_constructor_acceptsFloorBpsExactly10000() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.floorBps = 10_000;
        assertEq(_deploy(m).mandate().floorBps, 10_000);
    }

    function test_constructor_revertsWhenMinWidthBelowTickSpacing() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.minWidth = 59;
        _expectRevertOnDeploy(m, MandateValidation.MinWidthBelowTickSpacing.selector);
    }

    function test_constructor_revertsWhenMinWidthAboveMaxWidth() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.minWidth = 12_060;
        _expectRevertOnDeploy(m, MandateValidation.MinWidthAboveMaxWidth.selector);
    }

    function test_constructor_revertsWhenMinWidthNotMultipleOfTickSpacing() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.minWidth = 630;
        _expectRevertOnDeploy(m, MandateValidation.WidthNotMultipleOfTickSpacing.selector);
    }

    function test_constructor_revertsWhenMaxWidthNotMultipleOfTickSpacing() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.maxWidth = 12_030;
        _expectRevertOnDeploy(m, MandateValidation.WidthNotMultipleOfTickSpacing.selector);
    }

    function test_constructor_acceptsMinWidthEqualToTickSpacingAndMaxWidth() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.minWidth = 60;
        m.maxWidth = 60;
        assertEq(_deploy(m).mandate().maxWidth, 60);
    }

    function test_constructor_revertsWhenMaxRebalancesPerEpochIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.maxRebalancesPerEpoch = 0;
        _expectRevertOnDeploy(m, MandateValidation.ZeroRebalancesPerEpoch.selector);
    }

    function test_constructor_revertsWhenEpochLengthIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.epochLength = 0;
        _expectRevertOnDeploy(m, MandateValidation.ZeroEpochLength.selector);
    }

    /// The original failure shape: a hook with epochLength 0 would have deployed and then bricked every poke.
    function test_constructor_hookWithZeroEpochLengthCannotBeDeployed() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.epochLength = 0;
        vm.expectRevert();
        this.deployExternal(m);
    }

    function test_constructor_acceptsEpochLengthOfOne() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.epochLength = 1;
        assertEq(_deploy(m).mandate().epochLength, 1);
    }

    /// Zero is legitimate for these (no interval, no moves) and divides nothing.
    function test_constructor_acceptsZeroForFieldsThatDivideNothing() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.minRebalanceInterval = 0;
        m.maxMoveBpsPerEpoch = 0;
        m.maxTickShift = 0;
        MandateValidation.validate(m);
    }

    /// Zero would let a receipt settle in the block it opens (steering note 11, ticket 18).
    function test_constructor_revertsWhenReceiptWindowIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.receiptWindow = 0;
        _expectRevertOnDeploy(m, MandateValidation.ZeroReceiptWindow.selector);
    }

    function test_constructor_acceptsReceiptWindowOfOneSecond() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.receiptWindow = 1;
        assertEq(_deploy(m).mandate().receiptWindow, 1);
    }

    /// Zero would let anyone force passive mode the moment the vault opens (steering note 11).
    function test_constructor_revertsWhenCuratorTimeoutIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curatorTimeout = 0;
        _expectRevertOnDeploy(m, MandateValidation.ZeroCuratorTimeout.selector);
    }

    function test_constructor_acceptsCuratorTimeoutOfOneSecond() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curatorTimeout = 1;
        assertEq(_deploy(m).mandate().curatorTimeout, 1);
    }

    /// A zero oracleMaxAge would make every deposit fail the staleness check (the spec gives no meaning to it).
    function test_constructor_revertsWhenOracleMaxAgeIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.oracleMaxAge = 0;
        _expectRevertOnDeploy(m, MandateValidation.ZeroOracleMaxAge.selector);
    }

    function test_constructor_acceptsOracleMaxAgeOfOneSecond() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.oracleMaxAge = 1;
        assertEq(_deploy(m).mandate().oracleMaxAge, 1);
    }

    function test_constructor_revertsWhenPerfFeeAbove5000() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.perfFeeBps = 5_001;
        _expectRevertOnDeploy(m, MandateValidation.PerfFeeTooHigh.selector);
    }

    function test_constructor_acceptsPerfFeeExactly5000() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.perfFeeBps = 5_000;
        assertEq(_deploy(m).mandate().perfFeeBps, 5_000);
    }

    function test_constructor_revertsWhenOracleIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.oracle = address(0);
        _expectRevertOnDeploy(m, MandateValidation.ZeroOracle.selector);
    }

    function test_constructor_revertsWhenCuratorIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.curator = address(0);
        _expectRevertOnDeploy(m, MandateValidation.ZeroCurator.selector);
    }

    function test_constructor_revertsWhenTickSpacingIsZero() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.tickSpacing = 0;
        _expectRevertOnDeploy(m, MandateValidation.NonPositiveTickSpacing.selector);
    }

    function test_constructor_revertsWhenTickSpacingIsNegative() public {
        Mandate memory m = MandateFixtures.defaultMandate();
        m.tickSpacing = -60;
        _expectRevertOnDeploy(m, MandateValidation.NonPositiveTickSpacing.selector);
    }

    // ---- immutability (AC-2.8) ----

    /// @dev Reads the compiled ABI: no function is named like a mandate setter, owner or upgrade
    /// path, nothing is named set* or update*, and mandate() is present (the compiler makes it a view).
    function test_AC_2_8_abiHasNoSetterOwnerOrUpgradePath() public view {
        string memory json = vm.readFile("out/MandateHook.sol/MandateHook.json");
        string[] memory names = abi.decode(vm.parseJson(json, "$.abi[*].name"), (string[]));
        assertGt(names.length, 0);

        string[14] memory banned = [
            "setMandate",
            "updateMandate",
            "setCurator",
            "setOracle",
            "upgradeTo",
            "upgradeToAndCall",
            "owner",
            "transferOwnership",
            "renounceOwnership",
            "initialize",
            "reinitialize",
            "admin",
            "implementation",
            "proxiableUUID"
        ];
        bool sawMandate;
        for (uint256 i; i < names.length; i++) {
            bytes32 n = keccak256(bytes(names[i]));
            for (uint256 j; j < banned.length; j++) {
                assertTrue(n != keccak256(bytes(banned[j])), string.concat("forbidden function: ", names[i]));
            }
            if (n == keccak256("mandate")) sawMandate = true;
            assertFalse(
                _startsWith(names[i], "set") && n != keccak256("settleReceipt"), // settling a receipt is not a setter
                string.concat("setter: ", names[i])
            );
            assertFalse(_startsWith(names[i], "update"), string.concat("updater: ", names[i]));
        }
        assertTrue(sawMandate);
    }

    /// @dev The mandate sits in bytecode (immutables). The only storage after deployment is the share token's
    /// name and symbol (slots 3 and 4); every other early slot is empty.
    function test_AC_2_8_mandateIsNotInStorage() public {
        _deploy(MandateFixtures.defaultMandate());
        for (uint256 slot; slot < 32; slot++) {
            if (slot == 3 || slot == 4) continue; // ERC20 _name and _symbol
            assertEq(vm.load(HOOK, bytes32(slot)), bytes32(0));
        }
        assertEq(MandateHook(HOOK).name(), "Mandate Vault Share");
    }

    /// @dev Even the curator cannot change the mandate by call: setter guesses revert and
    /// mandate() is unchanged.
    function test_AC_2_8_curatorCannotChangeMandateByCall() public {
        MandateHook h = _deploy(MandateFixtures.defaultMandate());
        bytes memory beforeCall = abi.encode(h.mandate());
        bytes4[3] memory guesses = [
            bytes4(keccak256("setMandate((address))")),
            bytes4(keccak256("setCurator(address)")),
            bytes4(keccak256("transferOwnership(address)"))
        ];
        vm.startPrank(MandateFixtures.CURATOR);
        for (uint256 i; i < guesses.length; i++) {
            (bool ok,) = HOOK.call(abi.encodeWithSelector(guesses[i], address(0xBAD)));
            assertFalse(ok);
        }
        vm.stopPrank();
        assertEq(abi.encode(h.mandate()), beforeCall);
    }

    function _startsWith(string memory s, string memory prefix) internal pure returns (bool) {
        bytes memory a = bytes(s);
        bytes memory p = bytes(prefix);
        if (a.length < p.length) return false;
        for (uint256 i; i < p.length; i++) {
            if (a[i] != p[i]) return false;
        }
        return true;
    }
}
