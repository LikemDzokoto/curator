// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";

contract MandatePoolTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;

    uint160 constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );
    // An address whose low 14 bits are exactly the permission flags.
    address constant HOOK = address(uint160(0x4444 << 144) | FLAGS);
    int24 constant SPACING = 60;
    uint24 constant FEE = 3000;

    MandateHook hook;

    function setUp() public {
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

    function _bound() internal returns (PoolKey memory k) {
        k = _key(currency0, currency1, FEE, SPACING);
        manager.initialize(k, SQRT_PRICE_1_1);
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

    function test_U5_addLiquidityThroughRouterReverts() public {
        PoolKey memory k = _bound();
        (uint256 g0, uint256 g1) = _feeGrowth(k);
        vm.expectRevert(_wrapped(IHooks.beforeAddLiquidity.selector, MandateHook.OnlyVault.selector));
        modifyLiquidityRouter.modifyLiquidity(k, ModifyLiquidityParams(-120, 120, 1e18, 0), ZERO_BYTES);
        (uint256 h0, uint256 h1) = _feeGrowth(k);
        assertEq(h0, g0);
        assertEq(h1, g1);
        emit log_named_uint("pool liquidity after refused add", uint256(StateLibrary.getLiquidity(manager, k.toId())));
        assertEq(StateLibrary.getLiquidity(manager, k.toId()), 0);
    }

    // ---- beforeDonate (U-6, AC-8.1) ----

    function test_U6_AC_8_1_donateReverts_feeGrowthUnchanged() public {
        PoolKey memory k = _bound();
        (uint256 g0, uint256 g1) = _feeGrowth(k);
        vm.expectRevert(_wrapped(IHooks.beforeDonate.selector, MandateHook.DonationsDisabled.selector));
        donateRouter.donate(k, 1e18, 1e18, ZERO_BYTES);
        (uint256 h0, uint256 h1) = _feeGrowth(k);
        assertEq(h0, g0, "feeGrowth0 changed");
        assertEq(h1, g1, "feeGrowth1 changed");
    }

    function test_AC_8_1_donateRevertsForAnyCaller() public {
        PoolKey memory k = _bound();
        vm.startPrank(address(0xD0D0));
        vm.expectRevert(_wrapped(IHooks.beforeDonate.selector, MandateHook.DonationsDisabled.selector));
        donateRouter.donate(k, 1, 0, ZERO_BYTES);
        vm.stopPrank();
    }
}
