// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {V4Quoter} from "@uniswap/v4-periphery/src/lens/V4Quoter.sol";
import {IV4Quoter} from "@uniswap/v4-periphery/src/interfaces/IV4Quoter.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MandateHookHarness} from "./utils/MandateHookHarness.sol";

/// beforeSwap: the block-open snapshot (spec 7.1), zero delta and no fee override, router quoting.
contract MandateSwapTest is HookedPoolBase {
    using PoolIdLibrary for PoolKey;

    int24 constant RANGE = 6000; // wide: about +-82% price, so fuzzed swaps stay inside the liquidity
    int256 constant LIQ = 1000e18;

    PoolId id;

    function setUp() public {
        _setUpHook();
        key = _bindAt(SQRT_PRICE_1_1);
        id = key.toId();
        _seedHooked(key, -RANGE, RANGE, LIQ);
        vm.roll(100);
    }

    function _tick() internal view returns (int24 t) {
        (, t,,) = StateLibrary.getSlot0(manager, id);
    }

    // ---- U-7 ----

    function test_U7_firstSwapOfBlockStoresPreSwapTick() public {
        int24 before_ = _tick();
        assertEq(hook.openBlock(), 0, "nothing recorded yet");
        swap(key, true, -50e18, ZERO_BYTES);
        int24 after_ = _tick();
        emit log_named_int("pre-swap tick", before_);
        emit log_named_int("post-swap tick", after_);
        assertTrue(after_ != before_, "the swap must move the tick");
        assertEq(hook.openTick(), before_, "open is the PRE-swap tick");
        assertEq(hook.openBlock(), block.number);
    }

    function test_U7_secondSwapInSameBlockLeavesOpenUnchanged() public {
        int24 open = _tick();
        swap(key, true, -50e18, ZERO_BYTES);
        int24 mid = _tick();
        swap(key, true, -50e18, ZERO_BYTES);
        assertTrue(_tick() != mid, "second swap moved the tick again");
        assertEq(hook.openTick(), open, "open unchanged by the in-block push");
        assertEq(hook.openBlock(), block.number);
    }

    function test_U7_nextBlockUpdatesOpen() public {
        swap(key, true, -50e18, ZERO_BYTES);
        int24 afterFirstBlock = _tick();
        vm.roll(block.number + 1);
        swap(key, false, -10e18, ZERO_BYTES);
        assertEq(hook.openTick(), afterFirstBlock, "new block: open = tick the block started at");
        assertEq(hook.openBlock(), block.number);
    }

    function test_U7_negativeTickIsStoredWithItsSign() public {
        swap(key, true, -300e18, ZERO_BYTES);
        int24 t = _tick();
        assertLt(t, 0, "price below 1");
        vm.roll(block.number + 1);
        swap(key, true, -1e18, ZERO_BYTES);
        assertEq(hook.openTick(), t);
    }

    // ---- F-1 ----

    /// Random swap sequences: a model tracks the first swap of each block; the open tick is its pre-swap tick.
    function testFuzz_F1_openTickIsPreSwapTickOfBlocksFirstSwap(uint256 seed) public {
        uint256 lastBlock = 0;
        int24 expectedOpen;
        for (uint256 i = 0; i < 12; i++) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            if (seed % 3 == 0) vm.roll(block.number + 1 + (seed >> 8) % 5);
            bool zeroForOne = (seed >> 16) % 2 == 0;
            int256 amount = -int256(1e15 + (seed >> 32) % 20e18);
            int24 pre = _tick();
            if (block.number != lastBlock) {
                expectedOpen = pre;
                lastBlock = block.number;
            }
            swap(key, zeroForOne, amount, ZERO_BYTES);
            assertEq(hook.openTick(), expectedOpen, "open tick");
            assertEq(hook.openBlock(), block.number);
        }
    }

    // ---- U-8: zero delta, no fee override ----

    function _unhookedTwin() internal returns (PoolKey memory k2) {
        k2 = PoolKey(currency0, currency1, FEE, SPACING, IHooks(address(0)));
        manager.initialize(k2, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(k2, ModifyLiquidityParams(-RANGE, RANGE, LIQ, 0), ZERO_BYTES);
    }

    function test_U8_hookedSwapEqualsUnhookedSwap_bothDirectionsBothModes() public {
        PoolKey memory k2 = _unhookedTwin();
        bool[2] memory dirs = [true, false];
        int256[2] memory amounts = [int256(-7e18), int256(3e18)]; // exact input, exact output
        for (uint256 d = 0; d < 2; d++) {
            for (uint256 a = 0; a < 2; a++) {
                BalanceDelta hooked = swap(key, dirs[d], amounts[a], ZERO_BYTES);
                BalanceDelta plain = swap(k2, dirs[d], amounts[a], ZERO_BYTES);
                emit log_named_int("hooked amount0", hooked.amount0());
                emit log_named_int("plain  amount0", plain.amount0());
                assertEq(BalanceDelta.unwrap(hooked), BalanceDelta.unwrap(plain), "delta differs");
                (uint160 p1, int24 t1,, uint24 f1) = StateLibrary.getSlot0(manager, id);
                (uint160 p2, int24 t2,, uint24 f2) = StateLibrary.getSlot0(manager, k2.toId());
                assertEq(p1, p2, "price differs");
                assertEq(t1, t2, "tick differs");
                assertEq(f1, f2, "lp fee differs");
            }
        }
    }

    function testFuzz_U8_hookedEqualsUnhooked(bool zeroForOne, bool exactIn, uint128 raw) public {
        PoolKey memory k2 = _unhookedTwin();
        int256 amt = int256(bound(uint256(raw), 1e12, 20e18));
        if (exactIn) amt = -amt;
        BalanceDelta hooked = swap(key, zeroForOne, amt, ZERO_BYTES);
        BalanceDelta plain = swap(k2, zeroForOne, amt, ZERO_BYTES);
        assertEq(BalanceDelta.unwrap(hooked), BalanceDelta.unwrap(plain));
    }

    // ---- U-8b / F-8: V4Quoter parity ----

    function _quoter() internal returns (V4Quoter) {
        return new V4Quoter(manager);
    }

    function _quoteIn(V4Quoter q, bool zeroForOne, uint128 amt) internal returns (uint256 out) {
        (out,) = q.quoteExactInputSingle(IV4Quoter.QuoteExactSingleParams(key, zeroForOne, amt, ZERO_BYTES));
    }

    function _quoteOut(V4Quoter q, bool zeroForOne, uint128 amt) internal returns (uint256 inAmt) {
        (inAmt,) = q.quoteExactOutputSingle(IV4Quoter.QuoteExactSingleParams(key, zeroForOne, amt, ZERO_BYTES));
    }

    function _outOf(BalanceDelta d, bool zeroForOne) internal pure returns (uint256) {
        return uint256(int256(zeroForOne ? d.amount1() : d.amount0()));
    }

    function _inOf(BalanceDelta d, bool zeroForOne) internal pure returns (uint256) {
        return uint256(-int256(zeroForOne ? d.amount0() : d.amount1()));
    }

    function test_U8b_quoterMatchesRealSwap_exactInput_bothDirections() public {
        V4Quoter q = _quoter();
        for (uint256 i = 0; i < 2; i++) {
            bool zfo = i == 0;
            uint256 quoted = _quoteIn(q, zfo, 5e18);
            BalanceDelta d = swap(key, zfo, -5e18, ZERO_BYTES);
            emit log_named_uint(zfo ? "exact-in 0->1 quoted" : "exact-in 1->0 quoted", quoted);
            assertEq(quoted, _outOf(d, zfo), "quote != swap output");
            assertGt(quoted, 0);
        }
    }

    function test_U8b_quoterMatchesRealSwap_exactOutput_bothDirections() public {
        V4Quoter q = _quoter();
        for (uint256 i = 0; i < 2; i++) {
            bool zfo = i == 0;
            uint256 quoted = _quoteOut(q, zfo, 4e18);
            BalanceDelta d = swap(key, zfo, int256(4e18), ZERO_BYTES);
            emit log_named_uint(zfo ? "exact-out 0->1 quoted in" : "exact-out 1->0 quoted in", quoted);
            assertEq(quoted, _inOf(d, zfo), "quote != swap input");
            assertEq(_outOf(d, zfo), 4e18);
        }
    }

    function test_U8b_quoteDoesNotChangeHookState() public {
        V4Quoter q = _quoter();
        swap(key, true, -1e18, ZERO_BYTES);
        (int24 t, uint64 b) = (hook.openTick(), hook.openBlock());
        vm.roll(block.number + 3);
        _quoteIn(q, false, 1e18);
        assertEq(hook.openTick(), t, "quote must not record an open");
        assertEq(hook.openBlock(), b);
    }

    /// F-8 (U-8c): random amounts and directions inside the band, price pushed first by a random swap.
    function testFuzz_F8_quoterMatchesSwap(bool zeroForOne, bool exactIn, uint128 raw, uint128 push) public {
        V4Quoter q = _quoter();
        swap(key, push % 2 == 0, -int256(bound(uint256(push), 1e12, 30e18)), ZERO_BYTES);
        uint128 amt = uint128(bound(uint256(raw), 1e12, 20e18));
        if (exactIn) {
            uint256 quoted = _quoteIn(q, zeroForOne, amt);
            BalanceDelta d = swap(key, zeroForOne, -int256(uint256(amt)), ZERO_BYTES);
            assertEq(quoted, _outOf(d, zeroForOne));
        } else {
            uint256 quoted = _quoteOut(q, zeroForOne, amt);
            BalanceDelta d = swap(key, zeroForOne, int256(uint256(amt)), ZERO_BYTES);
            assertEq(quoted, _inOf(d, zeroForOne));
        }
    }

    // ---- _recordOpen(): the hook's own actions skip beforeSwap, so later tickets call it directly ----

    function _useHarness() internal returns (MandateHookHarness h) {
        _etchHarness();
        h = MandateHookHarness(HOOK);
    }

    function test_recordOpen_firstCallOfBlockStoresCurrentTick() public {
        MandateHookHarness h = _useHarness();
        swap(key, true, -50e18, ZERO_BYTES);
        vm.roll(block.number + 1);
        int24 t = _tick();
        h.recordOpen();
        assertEq(h.openTick(), t);
        assertEq(h.openBlock(), block.number);
    }

    function test_recordOpen_sameBlockLeavesOpenUnchanged() public {
        MandateHookHarness h = _useHarness();
        vm.roll(block.number + 1);
        int24 t = _tick();
        h.recordOpen();
        swap(key, true, -50e18, ZERO_BYTES); // moves the price; beforeSwap finds the block already recorded
        h.recordOpen();
        assertEq(h.openTick(), t);
    }

    function test_recordOpen_nextBlockUpdates() public {
        MandateHookHarness h = _useHarness();
        h.recordOpen();
        swap(key, true, -50e18, ZERO_BYTES);
        int24 moved = _tick();
        vm.roll(block.number + 1);
        h.recordOpen();
        assertEq(h.openTick(), moved);
        assertEq(h.openBlock(), block.number);
    }
}
