// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MandateHook} from "../../src/MandateHook.sol";
import {Mandate, Slot} from "../../src/libraries/MandateTypes.sol";

/// @notice TEST ONLY. The shipped hook has no deposit path until ticket 9, so tests that need positions owned by
/// the hook use this: it adds one extra unlock action (100) that puts liquidity into a slot and closes the delta
/// with the hook's own `_resolve`, exactly as the real actions will. The beforeAddLiquidity gate is the real one
/// (the hook's own calls skip it, v4 Hooks.noSelfCall). Never deployed outside tests.
contract MandateVaultHarness is MandateHook {
    uint8 internal constant ADD_TO_SLOT = 100;

    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer)
        MandateHook(_poolManager, m, _initializer)
    {}

    /// Pull tokens from the caller into the hook and book them as idle.
    function fundIdle(uint256 a0, uint256 a1) external {
        IERC20(Currency.unwrap(_poolKey.currency0)).transferFrom(msg.sender, address(this), a0);
        IERC20(Currency.unwrap(_poolKey.currency1)).transferFrom(msg.sender, address(this), a1);
        idle0 += a0;
        idle1 += a1;
    }

    /// Add `liquidity` to slot `i` over [lower, upper], paying from idle.
    function addToSlot(uint256 i, int24 lower, int24 upper, uint128 liquidity) external nonReentrant {
        poolManager.unlock(abi.encode(ADD_TO_SLOT, abi.encode(i, lower, upper, liquidity)));
    }

    function _dispatch(uint8 action, bytes memory args) internal override returns (bytes memory) {
        if (action != ADD_TO_SLOT) return super._dispatch(action, args);
        (uint256 i, int24 lower, int24 upper, uint128 liquidity) = abi.decode(args, (uint256, int24, int24, uint128));
        _pokeAll();
        Slot storage s = _slots[i];
        if (s.liquidity == 0) {
            s.tickLower = lower;
            s.tickUpper = upper;
        }
        (BalanceDelta delta,) = poolManager.modifyLiquidity(
            _poolKey, ModifyLiquidityParams(s.tickLower, s.tickUpper, int256(uint256(liquidity)), bytes32(i)), ""
        );
        s.liquidity += liquidity;
        if (!_skipSettle) _resolve(delta);
        return "";
    }

    bool internal _skipSettle;

    /// Test only: the next ADD_TO_SLOT pays nothing, to show the PoolManager refuses an unsettled delta.
    function skipSettleNext() external {
        _skipSettle = true;
    }

    function resolveForTest(BalanceDelta d) external {
        _resolve(d);
    }
}
