// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";

/// @title DemoRouter
/// @notice The smallest swap router the demo needs: one exact-input swap with a price limit, paid by and paid out to
/// the caller (who approves this router first). The unlock, swap, settle and take shape follows v4-core's test
/// router `PoolSwapTest`; written fresh here. Demo only: no slippage minimum beyond the price limit, no deadline.
contract DemoRouter is IUnlockCallback {
    using CurrencySettler for Currency;

    IPoolManager public immutable manager;

    error NotPoolManager();

    constructor(IPoolManager _manager) {
        manager = _manager;
    }

    /// @notice Swap towards `sqrtPriceLimitX96`, spending at most `maxIn` of the input token. Only what the pool
    /// actually takes is pulled from the caller.
    function swap(PoolKey calldata key, bool zeroForOne, uint256 maxIn, uint160 sqrtPriceLimitX96)
        external
        returns (BalanceDelta delta)
    {
        // Negative amountSpecified is exact input in v4. A demo amount is far below 2^255.
        // forge-lint: disable-next-line(unsafe-typecast)
        SwapParams memory p = SwapParams(zeroForOne, -int256(maxIn), sqrtPriceLimitX96);
        delta = abi.decode(manager.unlock(abi.encode(msg.sender, key, p)), (BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(manager)) revert NotPoolManager();
        (address payer, PoolKey memory key, SwapParams memory p) = abi.decode(data, (address, PoolKey, SwapParams));
        BalanceDelta delta = manager.swap(key, p, "");
        _close(key.currency0, payer, delta.amount0());
        _close(key.currency1, payer, delta.amount1());
        return abi.encode(delta);
    }

    function _close(Currency c, address payer, int128 amount) private {
        // Each cast is of a value whose sign was just checked.
        // forge-lint: disable-next-line(unsafe-typecast)
        if (amount < 0) c.settle(manager, payer, uint256(uint128(-amount)), false);
        // forge-lint: disable-next-line(unsafe-typecast)
        else if (amount > 0) c.take(manager, payer, uint256(uint128(amount)), false);
    }
}
