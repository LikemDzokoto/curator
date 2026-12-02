// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MandateHook} from "../../src/MandateHook.sol";
import {Mandate} from "../../src/libraries/MandateTypes.sol";

/// @notice TEST ONLY. The real hook refuses every outside add-liquidity (only the vault, which arrives in a
/// later ticket, may add). Until then, tests seed liquidity by etching this code over the hook for one call
/// (see HookedPoolBase). It also exposes `_recordOpen`. Never deployed outside tests.
contract MandateHookHarness is MandateHook {
    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer)
        MandateHook(_poolManager, m, _initializer)
    {}

    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        return this.beforeAddLiquidity.selector;
    }

    function recordOpen() external {
        _recordOpen();
    }
}
