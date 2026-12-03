// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Slot, EpochStats} from "../src/libraries/MandateTypes.sol";
import {VaultTestBase} from "./utils/VaultTestBase.sol";

/// Unlock plumbing: dispatcher, settle and take, poke of every slot (ticket 8).
contract MandateVaultTest is VaultTestBase {
    using PoolIdLibrary for *;

    int24 constant LOWER1 = -600;
    int24 constant UPPER1 = 600;
    uint128 constant L_FLOOR = 1000e18;
    uint128 constant L_RANGE = 4000e18;

    function setUp() public {
        _setUpVault();
        vm.roll(100);
        vm.warp(1_000_000);
    }

    function _twoSlots() internal {
        _position(0, FULL_LOWER, FULL_UPPER, L_FLOOR);
        _position(1, LOWER1, UPPER1, L_RANGE);
    }

    /// Independent fee expectation: the LP side of a 0.30 percent pool takes 3000 / 1e6 of the input.
    function _expectedFee(uint256 amountIn) internal pure returns (uint256) {
        return amountIn * 3000 / 1_000_000;
    }

    function _wrapped(bytes4 hookFn, bytes4 reason) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            HOOK,
            hookFn,
            abi.encodeWithSelector(reason),
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    // ---- positions through the shared settle helper ----

    function test_vault_addToSlotSettlesExactlyWhatThePoolAsked() public {
        vault.fundIdle(10_000e18, 10_000e18);
        uint256 pm0 = currency0.balanceOf(address(manager));
        uint256 pm1 = currency1.balanceOf(address(manager));
        vault.addToSlot(1, LOWER1, UPPER1, L_RANGE);

        // Textbook amounts at sqrtP = 1 (tick 0), written out here and not read from v4's SqrtPriceMath:
        // amount0 = L (sU - sP) / (sU sP), amount1 = L (sP - sL), all in Q96.
        uint256 sP = uint256(SQRT_PRICE_1_1);
        uint256 sU = TickMath.getSqrtPriceAtTick(UPPER1);
        uint256 sL = TickMath.getSqrtPriceAtTick(LOWER1);
        uint256 want0 = FullMath.mulDiv(uint256(L_RANGE) << 96, sU - sP, sU) / sP;
        uint256 want1 = FullMath.mulDiv(uint256(L_RANGE), sP - sL, 1 << 96);
        uint256 paid0 = currency0.balanceOf(address(manager)) - pm0;
        uint256 paid1 = currency1.balanceOf(address(manager)) - pm1;
        emit log_named_uint("paid0", paid0);
        emit log_named_uint("expected0", want0);
        assertApproxEqAbs(paid0, want0, 2, "token0 paid");
        assertApproxEqAbs(paid1, want1, 2, "token1 paid");
        assertEq(vault.idle0(), 10_000e18 - paid0, "idle0 fell by what was paid");
        assertEq(vault.idle1(), 10_000e18 - paid1, "idle1 fell by what was paid");
        assertEq(_bal(currency0), vault.idle0(), "balance equals idle0");
        assertEq(_bal(currency1), vault.idle1(), "balance equals idle1");
        Slot memory s = vault.slotAt(1);
        assertEq(s.tickLower, LOWER1);
        assertEq(s.tickUpper, UPPER1);
        assertEq(s.liquidity, L_RANGE);
        assertEq(_poolLiquidity(1, LOWER1, UPPER1), L_RANGE, "stored liquidity equals the pool's");
    }

    function test_vault_payingMoreThanIdleReverts() public {
        vault.fundIdle(1e18, 1e18);
        // the pool asks for about 1.2e19 of token0 or token1 for this much liquidity; idle holds 1e18
        vm.expectRevert(
            abi.encodeWithSelector(
                MandateHook.InsufficientIdle.selector, Currency.unwrap(currency0), 1e18, uint256(_needed0())
            )
        );
        vault.addToSlot(1, LOWER1, UPPER1, L_RANGE);
        assertEq(vault.idle0(), 1e18, "nothing booked");
        assertEq(_bal(currency0), 1e18);
    }

    /// Token0 the pool asks for L_RANGE over [LOWER1, UPPER1] at tick 0, from the textbook formula.
    function _needed0() internal pure returns (uint256) {
        uint256 sP = uint256(SQRT_PRICE_1_1);
        uint256 sU = TickMath.getSqrtPriceAtTick(UPPER1);
        return FullMath.mulDivRoundingUp(FullMath.mulDivRoundingUp(uint256(L_RANGE) << 96, sU - sP, sU), 1, sP);
    }

    /// A skipped settle is refused by the PoolManager, not silently accepted.
    function test_vault_skippedSettleRevertsCurrencyNotSettled() public {
        vault.fundIdle(10_000e18, 10_000e18);
        vault.skipSettleNext();
        vm.expectRevert(bytes4(keccak256("CurrencyNotSettled()")));
        vault.addToSlot(1, LOWER1, UPPER1, L_RANGE);
    }

    /// Tokens sent straight to the hook are not idle: idle never moves, and the next poke still works.
    function test_vault_directDonationLeavesIdleUnchanged() public {
        _twoSlots();
        uint256 i0 = vault.idle0();
        uint256 i1 = vault.idle1();
        IERC20(Currency.unwrap(currency0)).transfer(HOOK, 7e18);
        IERC20(Currency.unwrap(currency1)).transfer(HOOK, 3e18);
        assertEq(vault.idle0(), i0, "idle0 unchanged by a donation");
        assertEq(vault.idle1(), i1, "idle1 unchanged by a donation");
        assertEq(_bal(currency0), i0 + 7e18, "the donation sits in the balance");
        swap(key, true, -1e18, ZERO_BYTES);
        (uint256 f0,) = vault.poke();
        assertEq(vault.idle0(), i0 + f0, "idle counts the fee, not the donation");
        assertGe(_bal(currency0), vault.idle0(), "balance never below idle");
        assertEq(_bal(currency0) - vault.idle0(), 7e18, "the stray tokens stay unclaimed");
        assertEq(_bal(currency1) - vault.idle1(), 3e18);
    }

    // ---- U-13: poke ----

    function test_U13_pokeMovesAccruedFeesIntoIdleAndRecordsThem() public {
        _twoSlots();
        uint256 idle0Before = vault.idle0();
        uint256 idle1Before = vault.idle1();
        uint256 bal0Before = _bal(currency0);
        uint256 bal1Before = _bal(currency1);

        swap(key, true, -1e18, ZERO_BYTES); // 1 token0 in: the fee is paid in token0
        swap(key, false, -2e18, ZERO_BYTES); // 2 token1 in: the fee is paid in token1
        (, int24 t,,) = StateLibrary.getSlot0(manager, id);
        assertTrue(t > LOWER1 && t < UPPER1, "swaps stayed inside the curator range");

        (uint256 f0, uint256 f1) = vault.poke();
        emit log_named_uint("fees0 collected", f0);
        emit log_named_uint("fees1 collected", f1);
        emit log_named_uint("expected fees0", _expectedFee(1e18));
        emit log_named_uint("expected fees1", _expectedFee(2e18));

        // Both slots are in range for both swaps, so together they earn the whole LP fee (a few wei of rounding).
        assertApproxEqAbs(f0, _expectedFee(1e18), 6, "fees0 vs 0.3% of the input");
        assertApproxEqAbs(f1, _expectedFee(2e18), 6, "fees1 vs 0.3% of the input");
        assertEq(vault.idle0(), idle0Before + f0, "idle0 grew by the fees");
        assertEq(vault.idle1(), idle1Before + f1, "idle1 grew by the fees");
        assertEq(_bal(currency0) - bal0Before, f0, "balance0 grew by the fees");
        assertEq(_bal(currency1) - bal1Before, f1, "balance1 grew by the fees");
        EpochStats memory e = vault.epochStats(vault.currentEpoch());
        assertEq(e.fees0, f0, "epoch fees0");
        assertEq(e.fees1, f1, "epoch fees1");

        (uint256 g0, uint256 g1) = vault.poke();
        assertEq(g0, 0);
        assertEq(g1, 0);
        assertEq(vault.epochStats(vault.currentEpoch()).fees0, f0, "no double counting");
    }

    function _slotCase(uint256 i) internal {
        int24 pad = int24(uint24(i)) * 60;
        int24 lo = i == 0 ? FULL_LOWER : -600 - pad;
        int24 hi = i == 0 ? FULL_UPPER : int24(600) + pad;
        _position(i, lo, hi, 2000e18);
        uint256 idleBefore = vault.idle0();
        swap(key, true, -3e18, ZERO_BYTES);
        (uint256 f0, uint256 f1) = vault.poke();
        emit log_named_uint("slot", i);
        emit log_named_uint("fees0", f0);
        assertApproxEqAbs(f0, _expectedFee(3e18), 3, "slot fee0");
        assertEq(f1, 0, "no token1 was swapped in");
        assertEq(vault.idle0(), idleBefore + f0, "idle0 includes the fee");
        assertEq(_bal(currency0), vault.idle0(), "balance equals idle");
    }

    /// A single slot earns the whole LP fee: proves each of the four slots is poked on its own.
    function test_U13_slot0IsPoked() public {
        _slotCase(0);
    }

    function test_U13_slot1IsPoked() public {
        _slotCase(1);
    }

    function test_U13_slot2IsPoked() public {
        _slotCase(2);
    }

    function test_U13_slot3IsPoked() public {
        _slotCase(3);
    }

    function test_vault_pokeOnEmptySlotsIsANoOp() public {
        // no slots at all
        (uint256 f0, uint256 f1) = vault.poke();
        assertEq(f0 + f1, 0);
        assertEq(vault.idle0() + vault.idle1(), 0);
        assertEq(vault.epochStats(vault.currentEpoch()).fees0, 0);
        // a position with no swaps yet: nothing to collect, no event
        _position(2, LOWER1, UPPER1, L_RANGE);
        uint256 idleBefore = vault.idle0();
        vm.recordLogs();
        (f0, f1) = vault.poke();
        assertEq(f0 + f1, 0, "no fees yet");
        assertEq(vault.idle0(), idleBefore);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != MandateHook.FeesCollected.selector, "no FeesCollected for an empty poke");
        }
    }

    function test_vault_pokeRecordsBlockOpenBeforeTouchingThePool() public {
        _twoSlots();
        swap(key, true, -1e18, ZERO_BYTES);
        (, int24 afterSwap,,) = StateLibrary.getSlot0(manager, id);
        vm.roll(block.number + 1);
        vault.poke();
        assertEq(vault.openBlock(), block.number);
        assertEq(vault.openTick(), afterSwap, "open is the tick the block started at");
    }

    // ---- dispatcher ----

    function test_vault_unlockCallbackRejectsEveryoneButThePoolManager() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        vault.unlockCallback(abi.encode(uint8(0), bytes("")));
        vm.prank(address(0xBAD));
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        vault.unlockCallback(abi.encode(uint8(0), bytes("")));
    }

    function testFuzz_vault_dispatcherRejectsUnknownActions(uint8 action) public {
        vm.assume(action > 7 && action != 100); // 7 Settle, 0 Poke, 1 DepositInitial, 2 Deposit, 3 Withdraw, 4 Rebalance, 5 Fallback, 6 Redeploy, 100 harness-only
        vm.prank(address(manager));
        vm.expectRevert(abi.encodeWithSelector(MandateHook.UnknownAction.selector, action));
        vault.unlockCallback(abi.encode(action, bytes("")));
    }

    // ---- gates unchanged ----

    function test_vault_beforeAddLiquidityStillRevertsOnlyVaultForOutsiders() public {
        _twoSlots();
        swap(key, true, -1e18, ZERO_BYTES);
        vault.poke();
        vm.expectRevert(_wrapped(IHooks.beforeAddLiquidity.selector, MandateHook.OnlyVault.selector));
        modifyLiquidityRouter.modifyLiquidity(key, ModifyLiquidityParams(-120, 120, 1e18, 0), ZERO_BYTES);
        // the hook's own position is untouched by the refused add
        assertEq(_poolLiquidity(1, LOWER1, UPPER1), L_RANGE);
    }

    // ---- accounting ----

    /// Random swaps, pokes and block rolls: idle equals the hook's balances, stored liquidity equals the pool's,
    /// and the epoch stats equal the sum of what every poke returned.
    function testFuzz_vault_idleEqualsBalancesAndStatsEqualFees(uint256 seed) public {
        _twoSlots();
        uint256 sum0;
        uint256 sum1;
        uint256 startIdle0 = vault.idle0();
        uint256 startIdle1 = vault.idle1();
        uint256 epoch0 = vault.currentEpoch();
        for (uint256 i = 0; i < 10; i++) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            if (seed % 4 == 0) vm.roll(block.number + 1);
            if (seed % 3 == 0) {
                (uint256 a, uint256 b) = vault.poke();
                sum0 += a;
                sum1 += b;
            } else {
                int256 amt = -int256(1e15 + (seed >> 8) % 3e18);
                swap(key, (seed >> 4) % 2 == 0, amt, ZERO_BYTES);
            }
            assertEq(_bal(currency0), vault.idle0(), "balance0 == idle0");
            assertEq(_bal(currency1), vault.idle1(), "balance1 == idle1");
        }
        (uint256 a2, uint256 b2) = vault.poke();
        sum0 += a2;
        sum1 += b2;
        assertEq(vault.idle0(), startIdle0 + sum0);
        assertEq(vault.idle1(), startIdle1 + sum1);
        assertEq(vault.epochStats(epoch0).fees0, sum0, "stats equal the pokes");
        assertEq(vault.epochStats(epoch0).fees1, sum1);
        assertEq(_poolLiquidity(0, FULL_LOWER, FULL_UPPER), vault.slotAt(0).liquidity);
        assertEq(_poolLiquidity(1, LOWER1, UPPER1), vault.slotAt(1).liquidity);
    }

    function test_vault_feesLandInTheEpochTheyWereCollectedIn() public {
        _twoSlots();
        swap(key, true, -1e18, ZERO_BYTES);
        (uint256 a,) = vault.poke();
        uint256 e0 = vault.currentEpoch();
        vm.warp(block.timestamp + 1 days);
        vm.roll(block.number + 1);
        swap(key, true, -1e18, ZERO_BYTES);
        (uint256 b,) = vault.poke();
        assertEq(vault.currentEpoch(), e0 + 1);
        assertEq(vault.epochStats(e0).fees0, a);
        assertEq(vault.epochStats(e0 + 1).fees0, b);
    }
}

/// A token that tries to call back into the hook whenever it moves, while armed.
contract ReentrantToken is MockERC20 {
    address public target;
    bool public armed;
    uint256 public attempts;
    bytes4[] public failures;

    constructor() MockERC20("EVIL", "EVIL", 18) {}

    function arm(address t, bool on) external {
        target = t;
        armed = on;
    }

    function failureCount() external view returns (uint256) {
        return failures.length;
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        if (armed) {
            attempts++;
            (bool ok, bytes memory ret) = target.call(abi.encodeWithSignature("poke()"));
            if (!ok) failures.push(bytes4(ret));
        }
        return super.transfer(to, amount);
    }
}

/// Reentrancy through a malicious token callback is blocked, on both the take and the settle path.
contract MandateReentrancyTest is VaultTestBase {
    using PoolIdLibrary for *;

    ReentrantToken evil;

    function setUp() public {
        _setUpHook();
        _installHarness();
        evil = new ReentrantToken();
        MockERC20 other = new MockERC20("OTHER", "OTH", 18);
        evil.mint(address(this), 1e30);
        other.mint(address(this), 1e30);
        (address a, address b) =
            address(evil) < address(other) ? (address(evil), address(other)) : (address(other), address(evil));
        currency0 = Currency.wrap(a);
        currency1 = Currency.wrap(b);
        key = _bindAt(SQRT_PRICE_1_1);
        id = key.toId();
        _approveAll(currency0);
        _approveAll(currency1);
        vm.roll(100);
    }

    function test_vault_reentrancyThroughTokenOnSettleIsBlocked() public {
        vault.fundIdle(10_000e18, 10_000e18);
        evil.arm(HOOK, true);
        vault.addToSlot(1, -600, 600, 4000e18); // the hook pays the pool: evil.transfer calls back
        evil.arm(HOOK, false);
        assertGt(evil.attempts(), 0, "the token did try");
        assertEq(evil.failureCount(), evil.attempts(), "every attempt failed");
        assertEq(evil.failures(0), ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        assertEq(_bal(currency0), vault.idle0());
        assertEq(_bal(currency1), vault.idle1());
    }

    function test_vault_reentrancyThroughTokenOnTakeIsBlocked() public {
        vault.fundIdle(10_000e18, 10_000e18);
        vault.addToSlot(1, -600, 600, 4000e18);
        swap(key, true, -1e18, ZERO_BYTES);
        swap(key, false, -1e18, ZERO_BYTES);
        evil.arm(HOOK, true);
        (uint256 f0, uint256 f1) = vault.poke(); // the pool pays the hook: evil.transfer calls back
        evil.arm(HOOK, false);
        assertGt(f0 + f1, 0);
        assertGt(evil.attempts(), 0, "the token did try");
        assertEq(evil.failureCount(), evil.attempts(), "every attempt failed");
        assertEq(evil.failures(0), ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        assertEq(_bal(currency0), vault.idle0());
        assertEq(_bal(currency1), vault.idle1());
    }
}

/// Nothing touches the pool before it is bound.
contract MandateUnboundTest is VaultTestBase {
    function setUp() public {
        _setUpHook();
        _installHarness();
    }

    function test_vault_pokeBeforePoolBoundReverts() public {
        vm.expectRevert(MandateHook.PoolNotBound.selector);
        vault.poke();
    }
}
