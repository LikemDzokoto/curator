// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Mandate, Slot} from "./libraries/MandateTypes.sol";
import {PriceGuard} from "./libraries/PriceGuard.sol";
import {Valuation} from "./libraries/Valuation.sol";
import {TokenOps} from "./libraries/TokenOps.sol";

/// @dev The part of the hook's public interface the lens reads. Every function is a plain getter on `MandateHook`.
interface IMandateHook {
    function poolManager() external view returns (IPoolManager);
    function bound() external view returns (bool);
    function mandate() external view returns (Mandate memory);
    function poolKey() external view returns (PoolKey memory);
    function slotAt(uint256 i) external view returns (Slot memory);
    function idle0() external view returns (uint256);
    function idle1() external view returns (uint256);
    function openTick() external view returns (int24);
    function openBlock() external view returns (uint64);
    function totalSupply() external view returns (uint256);
}

/// @title MandateLens
/// @notice Read-only views of one `MandateHook`, kept off the hook to keep it under the 24,576 byte limit (ADR 0005,
/// steering 21). Stateless and permissionless: it holds no funds, writes nothing, and only reads the hook through its
/// public getters, so nothing here can affect a deposit, a withdrawal or a rebalance. The frontend reads the lens
/// address from `deployments/<chainId>.json` (field `lens`). What the spec names on the hook itself (`mandate()`,
/// `epochStats(uint256)`, `hashRebalance`, `curatorNonce`, `slotAt`, `poke`) stays on the hook.
contract MandateLens {
    using PoolIdLibrary for PoolKey;

    /// @notice The pool has not been bound yet (same signature as the hook's error).
    error PoolNotBound();

    /// @notice The hook this lens reads.
    IMandateHook public immutable hook;

    constructor(IMandateHook _hook) {
        hook = _hook;
    }

    /// @notice All four slots (0 is the floor, 1 to 3 curator ranges).
    function slots() external view returns (Slot[4] memory) {
        return _slots();
    }

    /// @notice Value of the vault in token1 units at the block-open price (the open tick if this block has one, else the
    /// spot tick), for valuation only: shares are never priced from it (spec 5.4). Excludes fees not yet collected by a
    /// poke. A view: it can revert at an extreme price with huge balances, which is why no withdrawal path calls it.
    function nav() public view returns (uint256) {
        if (!hook.bound()) revert PoolNotBound();
        PoolKey memory key = hook.poolKey();
        (, int24 spot,,) = StateLibrary.getSlot0(hook.poolManager(), key.toId());
        int24 open = block.number == hook.openBlock() ? hook.openTick() : spot;
        return Valuation.nav(_slots(), hook.idle0(), hook.idle1(), Valuation.sqrtPriceAtTick(open));
    }

    /// @notice NAV per share in 1e18 scale (token1 value scaled to 18 decimals, over the share supply), 0 while there are
    /// no shares.
    function navPerShare() external view returns (uint256) {
        uint256 supply = hook.totalSupply();
        if (supply == 0) return 0;
        PoolKey memory key = hook.poolKey();
        return FullMath.mulDiv(TokenOps.scaleTo18(Currency.unwrap(key.currency1), nav()), 1e18, supply);
    }

    /// @notice The Chainlink price as a tick of this pool (spec 7.4): feed decimals read from the feed, token decimals
    /// from the pool's currencies, inversion and the staleness bound from the mandate. Reverts `OracleStale` or
    /// `OracleInvalid` on a bad answer. Read-only.
    function oracleTick() external view returns (int24) {
        if (!hook.bound()) revert PoolNotBound();
        Mandate memory m = hook.mandate();
        PoolKey memory key = hook.poolKey();
        return PriceGuard.oracleTickFor(
            m.oracle, Currency.unwrap(key.currency0), Currency.unwrap(key.currency1), m.oracleInverted, m.oracleMaxAge
        );
    }

    function _slots() internal view returns (Slot[4] memory s) {
        for (uint256 i = 0; i < 4; i++) {
            s[i] = hook.slotAt(i);
        }
    }
}
