// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";

contract MandatePermissionsTest is Test {
    uint160 constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );

    function test_permissions_flagsAre0x28A0() public pure {
        assertEq(uint256(FLAGS), 0x28A0);
    }

    function test_permissions_enablesExactlyTheFourCallbacks() public {
        address hookAddr = address(FLAGS);
        deployCodeTo("MandateHook.sol", MandateFixtures.constructorArgs(address(0xBEEF), MandateFixtures.defaultMandate(), MandateFixtures.INITIALIZER), hookAddr);
        Hooks.Permissions memory p = MandateHook(hookAddr).getHookPermissions();
        assertTrue(p.beforeInitialize);
        assertTrue(p.beforeAddLiquidity);
        assertTrue(p.beforeSwap);
        assertTrue(p.beforeDonate);
        assertFalse(p.afterInitialize);
        assertFalse(p.afterAddLiquidity);
        assertFalse(p.beforeRemoveLiquidity);
        assertFalse(p.afterRemoveLiquidity);
        assertFalse(p.afterSwap);
        assertFalse(p.afterDonate);
        assertFalse(p.beforeSwapReturnDelta);
        assertFalse(p.afterSwapReturnDelta);
        assertFalse(p.afterAddLiquidityReturnDelta);
        assertFalse(p.afterRemoveLiquidityReturnDelta);
        // the address bits the PoolManager reads must equal the declared permissions
        assertTrue(Hooks.hasPermission(IHooks(hookAddr), Hooks.BEFORE_SWAP_FLAG));
    }

    function test_permissions_wrongAddressReverts() public {
        vm.expectRevert();
        new MandateHook(IPoolManager(address(0xBEEF)), MandateFixtures.defaultMandate(), MandateFixtures.INITIALIZER);
    }
}
