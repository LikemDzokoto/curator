// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";

contract MandatePoolTest is HookedPoolBase {
    using PoolIdLibrary for PoolKey;

    function setUp() public {
        _setUpHook();
    }

    function _bound() internal returns (PoolKey memory k) {
        return _bindAt(SQRT_PRICE_1_1);
    }

    /// The PoolManager wraps a hook revert (ERC-7751): WrappedError(hook, hookSelector, reason, details).
    function _wrapped(bytes4 hookFn, bytes4 reason) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            HOOK,
            hookFn,
            abi.encodeWithSelector(reason),
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    function _expectInitRevert(bytes4 reason) internal {
        vm.expectRevert(_wrapped(IHooks.beforeInitialize.selector, reason));
    }

    function _feeGrowth(PoolKey memory k) internal view returns (uint256, uint256) {
        return StateLibrary.getFeeGrowthInside(manager, k.toId(), -120, 120);
    }

    // ---- deployment at the flag address (AC-3.4) ----

    function test_AC_3_4_hookAtFlagAddressIsAcceptedByPoolManager() public {
        assertEq(uint160(HOOK) & Hooks.ALL_HOOK_MASK, 0x28A0);
        PoolKey memory k = _bound();
        assertTrue(hook.bound());
        assertEq(address(hook.poolKey().hooks), HOOK);
        (uint160 sqrtPrice,,,) = StateLibrary.getSlot0(manager, k.toId());
        assertEq(sqrtPrice, SQRT_PRICE_1_1);
    }

    function test_AC_3_4_hookAtWrongBitsAddressFails() public {
        address wrong = address(uint160(0x4444 << 144) | uint160(0x28A0 ^ Hooks.BEFORE_DONATE_FLAG));
        vm.expectRevert();
        this.deployAt(wrong);
    }

    function deployAt(address where) external {
        _deployHookAt(where, address(this));
    }

    // ---- beforeInitialize (U-1 to U-4) ----

    function test_U1_beforeInitialize_nonInitializerReverts() public {
        _expectInitRevert(MandateHook.NotInitializer.selector);
        vm.prank(address(0xBAD));
        manager.initialize(_key(currency0, currency1, FEE, SPACING), SQRT_PRICE_1_1);
        assertFalse(hook.bound());
    }

    function test_U2_beforeInitialize_secondPoolReverts() public {
        _bound();
        // a different fee gives a different pool id, still the same hook
        _expectInitRevert(MandateHook.PoolAlreadyBound.selector);
        manager.initialize(_key(currency0, currency1, 500, SPACING), SQRT_PRICE_1_1);
    }

    function test_U3_beforeInitialize_nativeCurrencyReverts() public {
        _expectInitRevert(MandateHook.NativeCurrencyUnsupported.selector);
        manager.initialize(_key(Currency.wrap(address(0)), currency1, FEE, SPACING), SQRT_PRICE_1_1);
        assertFalse(hook.bound());
    }

    function test_U4_beforeInitialize_wrongTickSpacingReverts() public {
        _expectInitRevert(MandateHook.WrongTickSpacing.selector);
        manager.initialize(_key(currency0, currency1, FEE, 10), SQRT_PRICE_1_1);
        assertFalse(hook.bound());
    }

    function test_beforeInitialize_dynamicFeeReverts() public {
        _expectInitRevert(MandateHook.DynamicFeeUnsupported.selector);
        manager.initialize(_key(currency0, currency1, 0x800000, SPACING), SQRT_PRICE_1_1);
    }

    function test_beforeInitialize_bindsPoolAndEmits() public {
        PoolKey memory k = _key(currency0, currency1, FEE, SPACING);
        vm.expectEmit(true, false, false, true, HOOK);
        emit MandateHook.PoolBound(k.toId(), currency0, currency1, FEE);
        manager.initialize(k, SQRT_PRICE_1_1);
        PoolKey memory got = hook.poolKey();
        assertEq(Currency.unwrap(got.currency0), Currency.unwrap(currency0));
        assertEq(Currency.unwrap(got.currency1), Currency.unwrap(currency1));
        assertEq(got.fee, FEE);
        assertEq(got.tickSpacing, SPACING);
    }

    function test_beforeInitialize_calledDirectlyReverts() public {
        vm.expectRevert(bytes4(keccak256("NotPoolManager()")));
        hook.beforeInitialize(address(this), _key(currency0, currency1, FEE, SPACING), SQRT_PRICE_1_1);
    }

    function test_constructor_zeroInitializerReverts() public {
        vm.expectRevert();
        this.deployAt2(address(uint160(0x6666 << 144) | FLAGS));
    }

    function deployAt2(address where) external {
        _deployHookAt(where, address(0));
    }

    function test_constructor_initializerIsExposed() public view {
        assertEq(hook.initializer(), address(this));
    }

    // ---- beforeAddLiquidity (U-5) ----

    /// Seed liquidity and trade once so the fee growth is non-zero: a refused action must then leave real numbers alone.
    function _boundWithFees() internal returns (PoolKey memory k) {
        k = _bound();
        _seedDeposit(500e18); // 100e18 of full-range liquidity in slot 0
        swap(k, true, -1e17, ZERO_BYTES);
        swap(k, false, -1e17, ZERO_BYTES);
        (uint256 g0, uint256 g1) = _feeGrowth(k);
        assertGt(g0, 0, "seed: feeGrowth0 should be non-zero");
        assertGt(g1, 0, "seed: feeGrowth1 should be non-zero");
    }

    function test_U5_addLiquidityThroughRouterReverts() public {
        PoolKey memory k = _boundWithFees();
        (uint256 g0, uint256 g1) = _feeGrowth(k);
        uint128 liq = StateLibrary.getLiquidity(manager, k.toId());
        vm.expectRevert(_wrapped(IHooks.beforeAddLiquidity.selector, MandateHook.OnlyVault.selector));
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-120, 120, 1e18, 0), ZERO_BYTES);
        (uint256 h0, uint256 h1) = _feeGrowth(k);
        assertEq(h0, g0);
        assertEq(h1, g1);
        emit log_named_uint("feeGrowth0 untouched", h0);
        emit log_named_uint("pool liquidity after refused add", uint256(StateLibrary.getLiquidity(manager, k.toId())));
        assertEq(StateLibrary.getLiquidity(manager, k.toId()), liq);
    }

    // ---- beforeDonate (U-6, AC-8.1) ----

    function test_U6_AC_8_1_donateReverts_feeGrowthUnchanged() public {
        PoolKey memory k = _boundWithFees();
        (uint256 g0, uint256 g1) = _feeGrowth(k);
        vm.expectRevert(_wrapped(IHooks.beforeDonate.selector, MandateHook.DonationsDisabled.selector));
        donateRouter.donate(k, 1e18, 1e18, ZERO_BYTES);
        (uint256 h0, uint256 h1) = _feeGrowth(k);
        assertEq(h0, g0, "feeGrowth0 changed");
        assertEq(h1, g1, "feeGrowth1 changed");
        emit log_named_uint("feeGrowth0 untouched", h0);
    }

    function test_AC_8_1_donateRevertsForAnyCaller() public {
        PoolKey memory k = _bound();
        vm.startPrank(address(0xD0D0));
        vm.expectRevert(_wrapped(IHooks.beforeDonate.selector, MandateHook.DonationsDisabled.selector));
        donateRouter.donate(k, 1, 0, ZERO_BYTES);
        vm.stopPrank();
    }
}
