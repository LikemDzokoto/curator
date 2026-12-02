// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Slot, EpochStats, Mandate, IMandateView} from "./MandateTypes.sol";
import {SlotOps} from "./SlotOps.sol";
import {TokenOps} from "./TokenOps.sol";
import {Valuation} from "./Valuation.sol";

/// @title VaultOps
/// @notice The bodies of poke, deposit and withdraw. `public`, so the hook reaches them with DELEGATECALL: they run as
/// the hook (its address talks to the PoolManager and owns the tokens, its storage pointers are written) and their code
/// stays out of the hook's size limit (ADR 0005, steering 21). They hold no state and take idle balances by value and
/// return the new ones, so the hook stays the only writer of `idle0` and `idle1`. The hook keeps the share token
/// (mint, burn), the guards and the events that carry the share count.
library VaultOps {
    using PoolIdLibrary for PoolKey;

    /// @notice Same signatures as the hook's, so the hook's ABI carries them.
    error NegativePokeDelta(int128 amount0, int128 amount1);
    error UnexpectedCredit(int128 amount);
    error ZeroShares();
    error ZeroDeposit();
    error SlippageExceeded(uint256 used0, uint256 used1, uint256 max0, uint256 max1);
    error BelowMinimum(uint256 out0, uint256 out1, uint256 min0, uint256 min1);
    event FeesCollected(uint256 indexed epoch, uint256 fees0, uint256 fees1);

    /// @notice What a deposit or a withdrawal needs besides storage pointers.
    struct Ctx {
        address who; // deposit: the payer; withdraw: the receiver
        uint256 shares;
        uint256 supply; // supply before the action (unused by the first deposit)
        uint256 limit0; // deposit: max to pay; withdraw: min to receive
        uint256 limit1;
        uint256 idle0;
        uint256 idle1;
        int24 openTick; // first deposit only: the guarded valuation tick
    }

    /// @notice Zero-delta modifyLiquidity on every non-empty slot, take the fees into idle and add them to the epoch's
    /// stats. Returns the fees and the new idle balances.
    function poke(
        IPoolManager pm,
        PoolKey storage key,
        Slot[4] storage slots,
        EpochStats storage e,
        uint256 epoch,
        uint256 idle0,
        uint256 idle1
    ) public returns (uint256 fees0, uint256 fees1, uint256 n0, uint256 n1) {
        BalanceDelta total;
        (fees0, fees1, total) = _collect(pm, key, slots);
        if (fees0 == 0 && fees1 == 0) return (0, 0, idle0, idle1);
        PoolKey memory k = key;
        (n0, n1) = SlotOps.resolve(pm, k.currency0, k.currency1, total, idle0, idle1);
        e.fees0 += fees0;
        e.fees1 += fees1;
        emit FeesCollected(epoch, fees0, fees1);
    }

    function _collect(IPoolManager pm, PoolKey storage key, Slot[4] storage slots)
        private
        returns (uint256 fees0, uint256 fees1, BalanceDelta total)
    {
        total = SlotOps.pokeAll(pm, key, slots);
        // A zero-delta call on an existing position can only pay out, never charge: refuse a negative outright.
        int128 a0 = total.amount0();
        int128 a1 = total.amount1();
        if (a0 < 0 || a1 < 0) revert NegativePokeDelta(a0, a1);
        // Both are non-negative here.
        // forge-lint: disable-next-line(unsafe-typecast)
        fees0 = uint256(uint128(a0));
        // forge-lint: disable-next-line(unsafe-typecast)
        fees1 = uint256(uint128(a1));
    }

    /// @notice The first deposit's pool and token work (spec 5.2): floorBps of each amount into slot 0 at spot, then the
    /// tokens in. `c.limit0` and `c.limit1` are the amounts, `c.shares` is the burned minimum (MIN_SHARES). Returns the
    /// shares (the deposit's value at the block-open price, 18 decimals, minus that minimum) and the new idle balances.
    /// The hook mints.
    function depositInitial(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, Ctx memory c)
        public
        returns (uint256 shares, uint256 n0, uint256 n1)
    {
        BalanceDelta delta = _placeFloor(pm, key, slots, c);
        PoolKey memory k = key;
        uint256 value = TokenOps.scaleTo18(
            Currency.unwrap(k.currency1), Valuation.value(c.limit0, c.limit1, Valuation.sqrtPriceAtTick(c.openTick))
        );
        if (value <= c.shares) revert ZeroShares();
        shares = value - c.shares;

        TokenOps.pull(Currency.unwrap(k.currency0), c.who, c.limit0);
        TokenOps.pull(Currency.unwrap(k.currency1), c.who, c.limit1);
        (n0, n1) = SlotOps.resolve(pm, k.currency0, k.currency1, delta, c.idle0 + c.limit0, c.idle1 + c.limit1);
    }

    function _placeFloor(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, Ctx memory c)
        private
        returns (BalanceDelta delta)
    {
        PoolKey memory k = key;
        (uint160 sqrtSpot,,,) = StateLibrary.getSlot0(pm, k.toId());
        Mandate memory m = IMandateView(address(this)).mandate();
        (int24 lower, int24 upper, uint128 liquidity) =
            Valuation.floorPosition(sqrtSpot, m.tickSpacing, c.limit0, c.limit1, m.floorBps);
        if (liquidity == 0) return delta;
        // A uint128 always fits an int256.
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 liquidityDelta = int256(uint256(liquidity));
        (delta,) = pm.modifyLiquidity(k, ModifyLiquidityParams(lower, upper, liquidityDelta, bytes32(0)), "");
        slots[0] = Slot(lower, upper, liquidity);
    }

    /// @notice A later deposit's pool and token work (spec 5.2): add the same fraction of every slot, pay for it and for
    /// the idle share (all rounded up against the depositor), enforce the maxima. Returns what was paid and the new idle
    /// balances. The hook mints.
    function deposit(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, Ctx memory c)
        public
        returns (uint256 used0, uint256 used1, uint256 n0, uint256 n1)
    {
        BalanceDelta delta = SlotOps.addPro(pm, key, slots, c.shares, c.supply);
        // The pool charges for the added liquidity (v4 rounds the amounts up); idle is bought at ceil as well.
        used0 = _debt(delta.amount0()) + FullMath.mulDivRoundingUp(c.idle0, c.shares, c.supply);
        used1 = _debt(delta.amount1()) + FullMath.mulDivRoundingUp(c.idle1, c.shares, c.supply);
        if (used0 == 0 && used1 == 0) revert ZeroDeposit();
        if (used0 > c.limit0 || used1 > c.limit1) revert SlippageExceeded(used0, used1, c.limit0, c.limit1);

        PoolKey memory k = key;
        TokenOps.pull(Currency.unwrap(k.currency0), c.who, used0);
        TokenOps.pull(Currency.unwrap(k.currency1), c.who, used1);
        // The pool's part is paid out of idle; what is left over is the depositor's share of idle.
        (n0, n1) = SlotOps.resolve(pm, k.currency0, k.currency1, delta, c.idle0 + used0, c.idle1 + used1);
    }

    /// @notice A withdrawal's pool and token work (spec 5.3): remove the same fraction of every slot, add the same
    /// fraction of idle (fixed before the removed liquidity lands in idle), all rounded down, enforce the caller's
    /// minimum and send the tokens. No guard, no oracle. Returns what was paid and the new idle balances.
    function withdraw(IPoolManager pm, PoolKey storage key, Slot[4] storage slots, Ctx memory c)
        public
        returns (uint256 out0, uint256 out1, uint256 n0, uint256 n1)
    {
        BalanceDelta delta = SlotOps.removePro(pm, key, slots, c.shares, c.supply);
        out0 = FullMath.mulDiv(c.idle0, c.shares, c.supply);
        out1 = FullMath.mulDiv(c.idle1, c.shares, c.supply);
        int128 d0 = delta.amount0();
        int128 d1 = delta.amount1();
        if (d0 < 0 || d1 < 0) revert NegativePokeDelta(d0, d1); // a removal never charges
        // Both are non-negative here.
        // forge-lint: disable-next-line(unsafe-typecast)
        out0 += uint256(uint128(d0));
        // forge-lint: disable-next-line(unsafe-typecast)
        out1 += uint256(uint128(d1));
        if (out0 < c.limit0 || out1 < c.limit1) revert BelowMinimum(out0, out1, c.limit0, c.limit1);

        PoolKey memory k = key;
        (n0, n1) = SlotOps.resolve(pm, k.currency0, k.currency1, delta, c.idle0, c.idle1); // lands in idle
        n0 -= out0;
        n1 -= out1;
        TokenOps.push(Currency.unwrap(k.currency0), c.who, out0);
        TokenOps.push(Currency.unwrap(k.currency1), c.who, out1);
    }

    /// @dev What the hook owes the pool for an add, as a positive number. An add never returns a credit.
    function _debt(int128 amount) private pure returns (uint256) {
        if (amount > 0) revert UnexpectedCredit(amount);
        // amount <= 0 here, so -amount is a non-negative int128 (an int128.min debt is impossible: v4 caps it).
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint256(uint128(-amount));
    }
}
