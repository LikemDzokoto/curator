// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MandateHook} from "../../src/MandateHook.sol";
import {MandateFixtures} from "./MandateFixtures.sol";

/// @notice Shared setup: a PoolManager, two funded tokens, and the real MandateHook at a flag address.
abstract contract HookedPoolBase is Test, Deployers {
    uint160 constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );
    // An address whose low 14 bits are exactly the permission flags.
    address constant HOOK = address(uint160(0x4444 << 144) | FLAGS);
    address constant SCRATCH = address(uint160(0x5555 << 144) | FLAGS);
    int24 constant SPACING = 60;
    uint24 constant FEE = 3000;

    MandateHook hook;

    function _setUpHook() internal {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        // The test contract is the initializer.
        _deployHookAt(HOOK, address(this));
        hook = MandateHook(HOOK);
    }

    function _deployHookAt(address where, address initializer) internal {
        deployCodeTo(
            "MandateHook.sol",
            MandateFixtures.constructorArgs(address(manager), MandateFixtures.defaultMandate(), initializer),
            where
        );
    }

    function _key(Currency c0, Currency c1, uint24 fee, int24 spacing) internal pure returns (PoolKey memory) {
        return PoolKey(c0, c1, fee, spacing, IHooks(HOOK));
    }

    /// Initialize the hooked pool at `sqrtPrice`.
    function _bindAt(uint160 sqrtPrice) internal returns (PoolKey memory k) {
        k = _key(currency0, currency1, FEE, SPACING);
        manager.initialize(k, sqrtPrice);
    }

    /// Put test-only harness code at the hook address (storage stays).
    function _etchHarness() internal {
        deployCodeTo(
            "MandateHookHarness.sol",
            MandateFixtures.constructorArgs(address(manager), MandateFixtures.defaultMandate(), address(this)),
            SCRATCH
        );
        vm.etch(HOOK, SCRATCH.code);
    }

    /// Add liquidity to the hooked pool. The real hook refuses outside adds, so the harness code is etched in
    /// for this one call and the real code is put back before returning.
    function _seedHooked(PoolKey memory k, int24 lower, int24 upper, int256 liquidity) internal {
        bytes memory real = HOOK.code;
        _etchHarness();
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(lower, upper, liquidity, 0), ZERO_BYTES);
        vm.etch(HOOK, real);
    }
}
