// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {HookedPoolBase} from "./HookedPoolBase.sol";
import {MandateFixtures} from "./MandateFixtures.sol";
import {MandateVaultHarness} from "./MandateVaultHarness.sol";

/// @notice Vault tests: the hook at its flag address is the test harness (real hook plus one test-only unlock
/// action that puts liquidity into a slot). Everything else, including the add-liquidity gate, is the real hook.
abstract contract VaultTestBase is HookedPoolBase {
    using PoolIdLibrary for PoolKey;

    MandateVaultHarness vault;
    PoolId id;

    int24 constant FULL_LOWER = -887220; // TickMath.minUsableTick(60)
    int24 constant FULL_UPPER = 887220;

    function _setUpVault() internal {
        _setUpHook();
        _installHarness();
        key = _bindAt(SQRT_PRICE_1_1);
        id = key.toId();
        _approveAll(currency0);
        _approveAll(currency1);
    }

    function _installHarness() internal {
        deployCodeTo(
            "MandateVaultHarness.sol",
            MandateFixtures.constructorArgs(address(manager), MandateFixtures.defaultMandate(), address(this)),
            HOOK
        );
        vault = MandateVaultHarness(HOOK);
        hook = vault;
    }

    function _approveAll(Currency c) internal {
        IERC20(Currency.unwrap(c)).approve(HOOK, type(uint256).max);
        IERC20(Currency.unwrap(c)).approve(address(swapRouter), type(uint256).max);
        IERC20(Currency.unwrap(c)).approve(address(modifyLiquidityRouter), type(uint256).max);
    }

    /// Fund idle and put `liquidity` into slot `i`, the way a deposit will.
    function _position(uint256 i, int24 lower, int24 upper, uint128 liquidity) internal {
        vault.fundIdle(10_000e18, 10_000e18);
        vault.addToSlot(i, lower, upper, liquidity);
    }

    function _bal(Currency c) internal view returns (uint256) {
        return IERC20(Currency.unwrap(c)).balanceOf(HOOK);
    }

    /// Liquidity of the hook's position for slot `slotIndex`, read from the PoolManager.
    function _poolLiquidity(uint256 slotIndex, int24 lower, int24 upper) internal view returns (uint128) {
        // Position.calculatePositionKey(owner, tickLower, tickUpper, salt)
        bytes32 positionId = keccak256(abi.encodePacked(HOOK, lower, upper, bytes32(slotIndex)));
        return StateLibrary.getPositionLiquidity(manager, id, positionId);
    }
}
