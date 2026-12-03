// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Demo} from "../script/Demo.s.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";
import {Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";

/// Runs the demo script's own `run()` on the test EVM and checks what it leaves behind.
contract DemoTest is Test {
    Demo demo;
    MandateHook hook;

    function setUp() public {
        vm.warp(1_700_000_000);
        demo = new Demo();
        demo.run();
        hook = demo.hook();
    }

    /// Every step of the flow happened: three rebalances, the three refusals with their numbers, and a withdrawal.
    function test_demo_fullFlowRunsAndRefusalsAreNamed() public view {
        assertEq(hook.receiptCount(), 3, "three curator-signed rebalances executed");
        assertEq(hook.curatorNonce(), 3, "refused intents used no nonce");
        assertEq(demo.shiftAttempted(), 1230, "ShiftTooLarge: 1230 against 1200");
        assertGt(demo.bandAttempted(), 150, "PriceOutOfBand after a real swap");
        assertGt(demo.budgetAttempted(), 5000, "MoveBudgetExceeded");
        assertGt(demo.sharesWithdrawn(), 0, "withdrew");
        assertGt(hook.totalSupply(), hook.MIN_SHARES() * 1000, "a partial exit, not a full one");
        assertEq(demo.movedBpsContract(), demo.movedBpsFloor() + 1, "moved bps rounded up");
    }

    /// The guard refusal comes from a real swap: the mock feed still holds only the round its constructor wrote.
    function test_demo_neverWritesTheOracle() public view {
        assertEq(MockV3Aggregator(demo.aggregator()).latestRound(), 1);
    }

    /// What the frontend shows: one open receipt, one positive and one negative, cumulative below the high-water mark.
    function test_demo_leavesOpenPositiveNegativeAndBelowHighWater() public view {
        DecisionReceipt memory good = hook.receipts(1);
        DecisionReceipt memory bad = hook.receipts(2);
        DecisionReceipt memory open = hook.receipts(3);
        assertTrue(good.settled && bad.settled, "both settled");
        assertGt(good.value, 0, "receipt 1 positive");
        assertLt(bad.value, 0, "receipt 2 negative");
        assertFalse(open.settled, "receipt 3 open");
        assertEq(hook.openReceipts(), 1);
        assertEq(hook.highWater(), good.value, "the mark is the peak, set by receipt 1");
        assertEq(hook.cumulativeReceipts(), good.value + bad.value);
        assertLt(hook.cumulativeReceipts(), hook.highWater(), "below the high-water mark");
        assertEq(hook.mandate().perfFeeBps, 0);
        assertEq(hook.balanceOf(hook.mandate().curator), 0, "pay is disabled: nothing minted");
    }
}
