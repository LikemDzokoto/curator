// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {MandateHook} from "../../src/MandateHook.sol";
import {Mandate, Rebalance, Slot, Receipt as DecisionReceipt, EpochStats} from "../../src/libraries/MandateTypes.sol";
import {BoundsCheck} from "../../src/libraries/BoundsCheck.sol";
import {SlotOps} from "../../src/libraries/SlotOps.sol";
import {VaultOps} from "../../src/libraries/VaultOps.sol";
import {PriceGuard} from "../../src/libraries/PriceGuard.sol";
import {RebalanceOps} from "../../src/libraries/RebalanceOps.sol";
import {MoveBase} from "../Mandate.Move.t.sol";
import {MandateFixtures} from "../utils/MandateFixtures.sol";
import {MockV3Aggregator} from "../utils/MockV3Aggregator.sol";
import {RevertingContract} from "../utils/BadFeeds.sol";
import {lensOf} from "../utils/LensHelper.sol";

/// @notice The invariant handler (04-TEST-PLAN.md, "Invariant tests"). It holds the curator key and drives deposit,
/// withdraw, transfers, executeRebalance (many intents invalid), swaps both ways (which push the price), time and
/// block warps, oracle updates and failures, fallbackToPassive, redeployPassive, settleReceipt and poke.
/// foundry.toml sets fail_on_revert = true: a call may only be refused with one of the documented errors listed per
/// action below; anything else fails the run. A withdrawal may never be refused at all.
contract MandateHandler is Test {
    using PoolIdLibrary for PoolKey;

    uint256 constant CURATOR_KEY = 0xC0DE;
    uint8 constant IDLE = 255;

    MandateHook public immutable h;
    PoolSwapTest public immutable router;
    PoolKey key;
    MockV3Aggregator immutable feed;
    bytes feedCode;
    address[3] public actors = [address(0xA1), address(0xA2), address(0xA3)];

    // reachability counters
    uint256 public deposits;
    uint256 public withdrawals;
    uint256 public withdrawalsOracleDead;
    uint256 public withdrawalsStale;
    uint256 public withdrawalsOutOfBand;
    uint256 public withdrawalsOpenReceipts;
    uint256 public withdrawalsPassive;
    uint256 public withdrawalsSilentCurator;
    uint256 public rebalances;
    uint256 public refusals;
    uint256 public settlements;
    uint256 public payments;
    uint256 public fallbacks;
    uint256 public redeploys;
    uint256 public swaps;
    uint256 public positiveReceipts;

    /// I-4 ghost: the shares announced by CuratorPaid, the only way the curator may gain shares.
    uint256 public curatorPaidShares;

    /// I-2 ghost: every (slot, range) a slot has ever held.
    struct Seen {
        uint8 slot;
        int24 lower;
        int24 upper;
    }

    Seen[] public seen;
    mapping(bytes32 => bool) known;

    constructor(MandateHook h_, PoolSwapTest r, PoolKey memory k) {
        h = h_;
        router = r;
        key = k;
        feed = MockV3Aggregator(MandateFixtures.ORACLE);
        feedCode = MandateFixtures.ORACLE.code;
        IERC20(Currency.unwrap(k.currency0)).approve(address(r), type(uint256).max);
        IERC20(Currency.unwrap(k.currency1)).approve(address(r), type(uint256).max);
        _remember();
    }

    function seenCount() external view returns (uint256) {
        return seen.length;
    }

    /// I-5: slot 0 never shrinks (nor moves) in any action that is not a withdrawal.
    modifier floorKept() {
        Slot memory b = h.slotAt(0);
        _;
        Slot memory a = h.slotAt(0);
        assertGe(a.liquidity, b.liquidity, "I-5: slot 0 liquidity fell outside a withdrawal");
        assertTrue(a.tickLower == b.tickLower && a.tickUpper == b.tickUpper, "I-5: slot 0 range moved");
        _remember();
    }

    function _remember() internal {
        for (uint8 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity == 0) continue;
            bytes32 id = keccak256(abi.encode(i, s.tickLower, s.tickUpper));
            if (known[id]) continue;
            known[id] = true;
            seen.push(Seen(i, s.tickLower, s.tickUpper));
        }
    }

    /// Re-raise any revert whose selector is not allowed here.
    function _only(bytes memory err, bytes4[] memory allowed) internal pure {
        bytes4 sel = bytes4(err);
        for (uint256 i; i < allowed.length; i++) {
            if (sel == allowed[i]) return;
        }
        assembly {
            revert(add(err, 32), mload(err))
        }
    }

    function _guardErrors(uint256 extra) internal pure returns (bytes4[] memory a) {
        a = new bytes4[](4 + extra);
        a[0] = PriceGuard.PriceOutOfBand.selector;
        a[1] = PriceGuard.OracleStale.selector;
        a[2] = PriceGuard.OracleInvalid.selector;
        a[3] = RevertingContract.Hostile.selector; // a dead feed's own revert reaches the guarded caller
    }

    function _spot() internal view returns (uint160 sqrtP, int24 tick) {
        (sqrtP, tick,,) = StateLibrary.getSlot0(h.poolManager(), key.toId());
    }

    function _oracleAlive() internal view returns (bool) {
        return keccak256(MandateFixtures.ORACLE.code) == keccak256(feedCode);
    }

    /// Revive the feed and answer the pool's current spot price, now (both tokens 18 decimals, feed 8).
    function _syncFeed() internal {
        if (!_oracleAlive()) vm.etch(MandateFixtures.ORACLE, feedCode);
        (uint160 s,) = _spot();
        feed.updateAnswer(int256(FullMath.mulDiv(FullMath.mulDiv(s, s, 1 << 96), 1e8, 1 << 96)));
    }

    function _pass(uint256 secs) internal {
        vm.warp(block.timestamp + secs);
        vm.roll(block.number + 1);
    }

    // ---- depositors ----

    function deposit(uint256 who, uint256 shares, bool fresh) external floorKept {
        if (fresh) {
            vm.roll(block.number + 1);
            _syncFeed();
        }
        address a = actors[who % 3];
        shares = bound(shares, 1, h.totalSupply() / 4 + 1);
        vm.prank(a);
        try h.deposit(shares, type(uint256).max, type(uint256).max, a) {
            deposits++;
        } catch (bytes memory err) {
            bytes4[] memory ok = _guardErrors(1);
            ok[4] = VaultOps.ZeroDeposit.selector;
            _only(err, ok);
        }
    }

    /// AC-6.4: no try/catch, so any refusal fails the run; and the feed is never touched.
    function withdraw(uint256 who, uint256 shares) external {
        address a = actors[who % 3];
        uint256 bal = h.balanceOf(a);
        if (bal == 0) return;
        shares = bound(shares, 1, bal);
        bool dead = !_oracleAlive();
        bool stale;
        bool outOfBand;
        if (!dead) {
            (,,, uint256 at,) = feed.latestRoundData();
            stale = block.timestamp - at > 25 hours;
            if (!stale) {
                (, int24 t) = _spot();
                int256 d = int256(t) - int256(lensOf(h).oracleTick());
                outOfBand = d > 150 || d < -150;
            }
        }
        uint256 supply = h.totalSupply();
        vm.startStateDiffRecording();
        vm.prank(a);
        h.withdraw(shares, 0, 0, a);
        Vm.AccountAccess[] memory acc = vm.stopAndReturnStateDiff();
        for (uint256 i; i < acc.length; i++) {
            assertTrue(acc[i].account != MandateFixtures.ORACLE, "AC-6.4: a withdrawal touched the oracle feed");
        }
        assertEq(h.balanceOf(a), bal - shares, "AC-6.4: wrong shares burned");
        assertEq(h.totalSupply(), supply - shares, "AC-6.4: supply");
        withdrawals++;
        if (dead) withdrawalsOracleDead++;
        if (stale) withdrawalsStale++;
        if (outOfBand) withdrawalsOutOfBand++;
        if (h.openReceipts() != 0) withdrawalsOpenReceipts++;
        if (h.passive()) withdrawalsPassive++;
        if (block.timestamp > uint256(h.lastCuratorActionAt()) + 3 days) withdrawalsSilentCurator++;
        _remember();
    }

    function transferShares(uint256 from, uint256 to, uint256 amount) external floorKept {
        address a = actors[from % 3];
        uint256 bal = h.balanceOf(a);
        if (bal == 0) return;
        vm.prank(a);
        h.transfer(actors[to % 3], bound(amount, 1, bal));
    }

    // ---- market, time, oracle ----

    function swap(bool zeroForOne, uint256 amount) public floorKept {
        uint128 liq = StateLibrary.getLiquidity(h.poolManager(), key.toId());
        if (liq < 1e6) return;
        // up to about 5% of in-range liquidity: enough to push the price past the 150-tick band
        amount = bound(amount, 1e3, uint256(liq) / 20);
        (, int24 t) = _spot();
        // keep the random walk within +-6000 ticks of the start
        if (t > 6000) zeroForOne = true;
        if (t < -6000) zeroForOne = false;
        uint160 limit = TickMath.getSqrtPriceAtTick(zeroForOne ? int24(-12000) : int24(12000));
        // half the calls are three round trips back to the starting price (fees, no net move); the rest push it
        if (_mix(amount) % 2 == 0) {
            _roundTrips(zeroForOne, amount, limit);
        } else {
            _trade(zeroForOne, amount, limit);
        }
        swaps++;
    }

    function _roundTrips(bool zeroForOne, uint256 amount, uint160 limit) internal {
        (uint160 start,) = _spot();
        for (uint256 i; i < 3; i++) {
            _trade(zeroForOne, amount, limit);
            (uint160 now_,) = _spot();
            if (now_ != start) _trade(!zeroForOne, 1e30, start);
        }
    }

    function _trade(bool zeroForOne, uint256 amountIn, uint160 limit) internal {
        router.swap(
            key,
            SwapParams(zeroForOne, -int256(amountIn), limit),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    /// Hash a fuzzed word before slicing it, so small and dictionary values do not collapse onto one choice.
    function _mix(uint256 x) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(x)));
    }

    function warpAndRefresh(uint256 secs) external floorKept {
        _pass(bound(secs, 1, 8 hours));
        _syncFeed();
    }

    function warpOnly(uint256 secs, uint256 blocks) external floorKept {
        vm.warp(block.timestamp + bound(secs, 0, 40 hours));
        vm.roll(block.number + bound(blocks, 0, 3));
    }

    /// The oracle disagrees (answer moved up to about +-5%) or dies.
    function breakOracle(uint256 seed) external floorKept {
        if (seed % 3 == 0) {
            vm.etch(MandateFixtures.ORACLE, address(new RevertingContract()).code);
        } else if (_oracleAlive()) {
            feed.updateAnswer(int256(bound(seed, 0.95e8, 1.05e8)));
        }
    }

    // ---- curator ----

    function rebalance(uint256 seed, bool prepare) public floorKept {
        seed = _mix(seed);
        if (prepare || (seed >> 128) % 4 != 0) {
            // a sound market: an hour on (a new epoch if this one is used up), a new block, a feed that agrees with spot
            EpochStats memory used = h.epochStats(h.currentEpoch());
            _pass(used.rebalances >= 4 || used.movedBps > 3500 ? 1 days : 1 hours);
            _syncFeed();
        }
        Ghost memory g;
        g.r = _intent(seed);
        g.flaw = (seed >> 200) % 24; // 0 wrong key, 1 wrong nonce, 2 expired, else sound
        if (g.flaw == 1) g.r.nonce += 1;
        if (g.flaw == 2) g.r.deadline = uint64(block.timestamp - 1);
        bytes memory sig = _sign(g.r, g.flaw == 0 ? 0xBAD : CURATOR_KEY);
        _snapshot(g);
        try h.executeRebalance(g.r, sig) returns (uint256 receiptId) {
            rebalances++;
            assertEq(receiptId, h.receiptCount(), "I-6: receipt opened");
            _checkIntent(g);
            _checkRate(g);
            _checkPrice(g);
        } catch (bytes memory err) {
            refusals++;
            _only(err, _rebalanceErrors());
        }
    }

    /// The intent and the state its bounds must have held against.
    struct Ghost {
        Rebalance r;
        uint256 flaw;
        Slot src;
        uint256 epoch;
        uint256 rebalancesBefore;
        uint256 movedBefore;
        uint256 lastAt;
        uint256 open;
        uint256 nonce;
        int24 spot;
        bool newBlock;
    }

    function _sign(Rebalance memory r, uint256 pk) internal view returns (bytes memory) {
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(pk, h.hashRebalance(r));
        return abi.encodePacked(rr, s, v);
    }

    function _snapshot(Ghost memory g) internal view {
        if (g.r.fromSlot >= 1 && g.r.fromSlot <= 3) g.src = h.slotAt(g.r.fromSlot);
        g.epoch = h.currentEpoch();
        EpochStats memory e = h.epochStats(g.epoch);
        g.rebalancesBefore = e.rebalances;
        g.movedBefore = e.movedBps;
        g.lastAt = h.lastRebalanceAt();
        g.open = h.openReceipts();
        g.nonce = h.curatorNonce();
        (, g.spot) = _spot();
        g.newBlock = block.number != h.openBlock();
    }

    // I-6: every executed rebalance satisfied every bound, re-checked from the ghost copy
    function _checkIntent(Ghost memory g) internal view {
        Rebalance memory r = g.r;
        assertGt(g.flaw, 2, "I-6: a badly signed, replayed or expired intent executed");
        assertEq(r.nonce, g.nonce, "I-6: nonce");
        assertGe(r.deadline, block.timestamp, "I-6: deadline");
        assertTrue(r.fromSlot == IDLE || (r.fromSlot >= 1 && r.fromSlot <= 3), "I-6: from slot");
        assertTrue(r.toSlot >= 1 && r.toSlot <= 3, "I-6: to slot");
        assertTrue(r.moveBps >= 1 && r.moveBps <= 10_000, "I-6: moveBps");
        assertTrue(r.tickLower % 60 == 0 && r.tickUpper % 60 == 0, "I-6: tick spacing");
        int256 width = int256(r.tickUpper) - r.tickLower;
        assertTrue(width >= 600 && width <= 12000, "I-6: width");
        int256 oldCenter = r.fromSlot == IDLE ? int256(h.openTick()) : (int256(g.src.tickLower) + g.src.tickUpper) / 2;
        assertLe(_abs((int256(r.tickLower) + r.tickUpper) / 2 - oldCenter), 1200, "I-6: shift");
    }

    function _checkRate(Ghost memory g) internal view {
        assertLt(g.rebalancesBefore, 4, "I-6: rebalances per epoch");
        if (g.lastAt != 0) assertGe(block.timestamp, g.lastAt + 1 hours, "I-6: interval");
        assertLt(g.open, 8, "I-6: open receipts");
        EpochStats memory e = h.epochStats(g.epoch);
        assertEq(e.rebalances, g.rebalancesBefore + 1, "I-6: counted once");
        assertGt(e.movedBps, g.movedBefore, "I-6: move counted");
        assertLe(e.movedBps, 5000, "I-6: move budget");
    }

    function _checkPrice(Ghost memory g) internal {
        int24 open_ = h.openTick();
        if (g.newBlock) assertEq(open_, g.spot, "I-6: block open");
        assertLe(_abs(int256(g.spot) - open_), 150, "I-6: spot against block open");
        assertLe(_abs(int256(open_) - lensOf(h).oracleTick()), 150, "I-6: block open against oracle");
    }

    function _rebalanceErrors() internal pure returns (bytes4[] memory ok) {
        ok = _guardErrors(14);
        ok[4] = MandateHook.BadSignature.selector;
        ok[5] = MandateHook.BadNonce.selector;
        ok[6] = MandateHook.Expired.selector;
        ok[7] = BoundsCheck.FloorIsUntouchable.selector;
        ok[8] = BoundsCheck.EmptySource.selector;
        ok[9] = BoundsCheck.TargetSlotOccupied.selector;
        ok[10] = BoundsCheck.WidthOutOfBounds.selector;
        ok[11] = BoundsCheck.ShiftTooLarge.selector;
        ok[12] = BoundsCheck.TooManyRebalances.selector;
        ok[13] = BoundsCheck.TooSoon.selector;
        ok[14] = BoundsCheck.TooManyOpenReceipts.selector;
        ok[15] = BoundsCheck.MoveBudgetExceeded.selector;
        ok[16] = BoundsCheck.NothingToMove.selector;
        ok[17] = SlotOps.InsufficientIdle.selector;
    }

    /// Mostly sound intents against the current slots; a few break a bound (floor, shift up to 1500, width 540).
    function _intent(uint256 seed) internal view returns (Rebalance memory r) {
        uint8 from = IDLE;
        uint8 empty; // a free slot, 0 if none
        for (uint8 k; k < 3; k++) {
            uint8 i = uint8((seed + k) % 3) + 1;
            if (h.slotAt(i).liquidity == 0) empty = i;
            else if ((seed >> 8) % 2 == 0) from = i;
        }
        uint8 to = empty != 0 ? empty : (from != IDLE ? from : uint8((seed >> 16) % 3) + 1);
        uint16 bps = uint16(100 + (seed >> 32) % 1400);
        if (from != IDLE && (empty == 0 || (seed >> 48) % 4 == 0)) {
            bps = 10_000;
            to = from;
        }
        if ((seed >> 56) % 32 == 0) from = 0;
        int24 width = int24(uint24(((seed >> 96) % 21 + 10) * 60)); // 600 to 1800
        if ((seed >> 112) % 32 == 0) width = 540; // too narrow
        (, int24 center) = _spot();
        if (from == IDLE) {
            // deploy on the side of the token that is idle: above spot takes token0, below takes token1
            if (h.idle0() > 2 * h.idle1()) center += width / 2 + 120;
            else if (h.idle1() > 2 * h.idle0()) center -= width / 2 + 120;
            else center += int24(int256((seed >> 64) % 601) - 300);
        } else if (from != 0) {
            Slot memory s = h.slotAt(from);
            // follow the price, at most 900 ticks from the old center
            int256 old = (int256(s.tickLower) + s.tickUpper) / 2;
            int256 d = center - old;
            if (d > 900) d = 900;
            if (d < -900) d = -900;
            center = int24(old + d + int256((seed >> 64) % 241) - 120);
        }
        if ((seed >> 80) % 16 == 0) center += (seed >> 88) % 2 == 0 ? int24(1500) : int24(-1500); // too far
        int24 lower = ((center - width / 2) / 60) * 60;
        // an idle deploy with no free slot adds to the target's own range
        if (empty == 0 && from == IDLE) {
            Slot memory t = h.slotAt(to);
            (lower, width) = (t.tickLower, t.tickUpper - t.tickLower);
        }
        r = Rebalance(from, to, lower, lower + width, bps, h.curatorNonce(), uint64(block.timestamp + 1 days));
    }

    function _abs(int256 x) internal pure returns (uint256) {
        return uint256(x < 0 ? -x : x);
    }

    // ---- permissionless ----

    function settleReceipt(uint256 seed, bool prepare) public floorKept {
        uint256 n = h.receiptCount();
        if (n == 0) return;
        seed = _mix(seed);
        prepare = prepare || (seed >> 128) % 4 != 0;
        uint256 id = seed % n + 1;
        for (uint256 k; k < n && h.receipts(id).settled; k++) {
            id = id % n + 1;
        }
        DecisionReceipt memory rc = h.receipts(id);
        if (prepare) {
            // two-way flow during the window, so ranges earn fees and some receipts come out positive
            uint128 liq = StateLibrary.getLiquidity(h.poolManager(), key.toId());
            (, int24 t) = _spot();
            if ((seed >> 64) % 2 == 0 && liq >= 1e6 && t > -6000 && t < 6000) {
                bool dir = (seed >> 72) % 2 == 0;
                _roundTrips(dir, liq / 40, TickMath.getSqrtPriceAtTick(dir ? int24(-12000) : int24(12000)));
            }
            if (block.timestamp < rc.settleAfter) vm.warp(rc.settleAfter);
            vm.roll(block.number + 1);
            _syncFeed();
        }
        vm.recordLogs();
        try h.settleReceipt(id) returns (int256 value) {
            settlements++;
            if (value > 0) positiveReceipts++;
            Vm.Log[] memory logs = vm.getRecordedLogs();
            for (uint256 i; i < logs.length; i++) {
                if (logs[i].emitter != address(h) || logs[i].topics[0] != MandateHook.CuratorPaid.selector) continue;
                (uint256 shares,) = abi.decode(logs[i].data, (uint256, int256));
                curatorPaidShares += shares;
                payments++;
                // ADR 0011: all pay so far stays within perfFeeBps of lifetime fees, at this settlement's price
                (uint256 f0, uint256 f1, uint256 paid) = h.feeBudget();
                uint160 p = TickMath.getSqrtPriceAtTick(h.openTick());
                uint256 fees = FullMath.mulDiv(FullMath.mulDiv(f0, p, 1 << 96), p, 1 << 96) + f1;
                assertLe(paid, fees * 1000 / 10_000, "I-4: curator pay above perfFeeBps of lifetime fees");
            }
        } catch (bytes memory err) {
            bytes4[] memory ok = _guardErrors(2);
            ok[4] = MandateHook.ReceiptNotReady.selector;
            ok[5] = MandateHook.ReceiptAlreadySettled.selector;
            _only(err, ok);
        }
    }

    function fallbackToPassive(uint256 seed, bool fresh) public floorKept {
        if (_mix(seed) % 8 == 0) _pass(3 days + 1); // the long silence is rare: mostly the call is refused
        if (fresh) _syncFeed();
        try h.fallbackToPassive() {
            fallbacks++;
        } catch (bytes memory err) {
            bytes4[] memory ok = new bytes4[](2);
            ok[0] = MandateHook.CuratorNotSilent.selector;
            ok[1] = PriceGuard.PriceOutOfBand.selector; // a push in this very block
            _only(err, ok);
        }
    }

    function redeployPassive(bool fresh) public floorKept {
        if (fresh) {
            vm.roll(block.number + 1);
            _syncFeed();
        }
        try h.redeployPassive() {
            redeploys++;
        } catch (bytes memory err) {
            bytes4[] memory ok = _guardErrors(1);
            ok[4] = MandateHook.NothingToRedeploy.selector;
            _only(err, ok);
        }
    }

    function poke() external floorKept {
        h.poke();
    }
}

/// @notice Test only. A pool token that calls back into the hook while the hook's action is moving tokens.
contract CallbackToken is MockERC20("R", "R", 18) {
    address public target;
    bytes public attack;
    uint256 public tries;
    bytes4 public refusal;

    function arm(address t, bytes calldata a) external {
        (target, attack, tries, refusal) = (t, a, 0, bytes4(0));
    }

    function _reenter() internal {
        if (target == address(0)) return;
        address t = target;
        target = address(0);
        (bool ok, bytes memory ret) = t.call(attack);
        tries++;
        refusal = ok ? bytes4(0) : bytes4(ret);
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        _reenter();
        return super.transfer(to, amount);
    }
}

/// @notice Invariants I-1 to I-7 of 04-TEST-PLAN.md on the real MandateHook, entered only through its public calls.
/// The test mandate is the architecture's (perfFeeBps 1000, so curator pay is exercised; the deploy default is 0).
contract MandateInvariantTest is MoveBase {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    MandateHandler handler;
    address curator;

    function setUp() public {
        Mandate memory m = _mandate(2000, 5000);
        _boot(m);
        curator = m.curator;
        handler = new MandateHandler(h, swapRouter, key);
        for (uint256 i; i < 3; i++) {
            address a = handler.actors(i);
            IERC20(Currency.unwrap(currency0)).transfer(a, 1e27);
            IERC20(Currency.unwrap(currency1)).transfer(a, 1e27);
            vm.startPrank(a);
            IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
            IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
            vm.stopPrank();
            h.transfer(a, h.balanceOf(address(this)) / (4 - i));
        }
        IERC20(Currency.unwrap(currency0)).transfer(address(handler), 1e27);
        IERC20(Currency.unwrap(currency1)).transfer(address(handler), 1e27);
        targetContract(address(handler));
        bytes4[] memory s = new bytes4[](12);
        s[0] = MandateHandler.deposit.selector;
        s[1] = MandateHandler.withdraw.selector;
        s[2] = MandateHandler.transferShares.selector;
        s[3] = MandateHandler.swap.selector;
        s[4] = MandateHandler.warpAndRefresh.selector;
        s[5] = MandateHandler.warpOnly.selector;
        s[6] = MandateHandler.breakOracle.selector;
        s[7] = MandateHandler.rebalance.selector;
        s[8] = MandateHandler.settleReceipt.selector;
        s[9] = MandateHandler.fallbackToPassive.selector;
        s[10] = MandateHandler.redeployPassive.selector;
        s[11] = MandateHandler.poke.selector;
        targetSelector(FuzzSelector(address(handler), s));
    }

    function _holders() internal view returns (address[5] memory) {
        return [handler.actors(0), handler.actors(1), handler.actors(2), address(this), curator];
    }

    /// I-3 and AC-6.4: any holder's full balance could be withdrawn right now (state restored afterwards), and the
    /// shares add up: holders plus the dead shares are the whole supply.
    function invariant_I3_AC64_everyHoldersFullBalanceCanBeWithdrawn() public {
        address[5] memory who = _holders();
        uint256 sum = h.balanceOf(address(0xdead));
        assertEq(sum, h.MIN_SHARES(), "I-3: dead shares");
        for (uint256 i; i < who.length; i++) {
            uint256 bal = h.balanceOf(who[i]);
            sum += bal;
            if (bal == 0) continue;
            uint256 snap = vm.snapshotState();
            vm.prank(who[i]);
            (bool ok,) = address(h).call(abi.encodeCall(MandateHook.withdraw, (bal, 0, 0, who[i])));
            assertTrue(ok, "I-3: a holder's full balance could not be withdrawn");
            vm.revertToState(snap);
        }
        assertEq(sum, h.totalSupply(), "I-3: shares do not add up to the supply");
    }

    /// I-1: the hook holds exactly its idle accounting, and no ERC-6909 claims.
    function invariant_I1_tokenBalancesEqualIdle() public view {
        assertEq(currency0.balanceOf(HOOK), h.idle0(), "I-1: token0");
        assertEq(currency1.balanceOf(HOOK), h.idle1(), "I-1: token1");
        assertEq(manager.balanceOf(HOOK, currency0.toId()), 0, "I-1: claims0");
        assertEq(manager.balanceOf(HOOK, currency1.toId()), 0, "I-1: claims1");
    }

    function _position(int24 lo, int24 hi, bytes32 salt) internal view returns (uint128) {
        return StateLibrary.getPositionLiquidity(manager, key.toId(), keccak256(abi.encodePacked(HOOK, lo, hi, salt)));
    }

    /// I-2: stored slot liquidity is the pool's, nothing is left at any range a slot ever held, and the dust salts
    /// hold liquidity exactly while their receipt is open.
    function invariant_I2_storedLiquidityAndDustMatchThePool() public view {
        for (uint256 k; k < handler.seenCount(); k++) {
            (uint8 i, int24 lo, int24 hi) = handler.seen(k);
            Slot memory s = h.slotAt(i);
            bool current = s.liquidity != 0 && s.tickLower == lo && s.tickUpper == hi;
            assertEq(_position(lo, hi, bytes32(uint256(i))), current ? s.liquidity : 0, "I-2: slot liquidity");
        }
        for (uint8 i; i < 4; i++) {
            Slot memory s = h.slotAt(i);
            if (s.liquidity != 0) {
                assertEq(_position(s.tickLower, s.tickUpper, bytes32(uint256(i))), s.liquidity, "I-2: current slot");
            }
        }
        uint256 open;
        for (uint256 id = 1; id <= h.receiptCount(); id++) {
            DecisionReceipt memory r = h.receipts(id);
            uint128 want = r.settled ? 0 : 1000;
            if (!r.settled) open++;
            if (r.oldLower != r.oldUpper) {
                assertEq(_position(r.oldLower, r.oldUpper, RebalanceOps.dustSalt(id, 0)), want, "I-2: old dust");
            }
            assertEq(_position(r.newLower, r.newUpper, RebalanceOps.dustSalt(id, 1)), want, "I-2: new dust");
        }
        assertEq(h.openReceipts(), open, "I-2: open receipt count");
    }

    /// I-4: the curator never gets tokens from the hook, and its shares come only through CuratorPaid.
    function invariant_I4_curatorGetsNoTokensAndSharesOnlyThroughCuratorPaid() public view {
        assertEq(currency0.balanceOf(curator), 0, "I-4: curator token0");
        assertEq(currency1.balanceOf(curator), 0, "I-4: curator token1");
        assertEq(h.balanceOf(curator), handler.curatorPaidShares(), "I-4: curator shares");
    }

    /// I-5: the floor never shrinks except by withdrawals (checked around every other handler call by `floorKept`);
    /// here: it still exists, since the dead shares can never leave.
    function invariant_I5_floorNeverFallsOutsideWithdrawals() public view {
        assertGt(h.slotAt(0).liquidity, 0, "I-5: the floor is gone");
    }

    /// I-6: every executed rebalance satisfied every bound (re-checked in the handler as it executes); here: the
    /// ghost count of executed rebalances is the hook's nonce and receipt count, so none slipped past the check.
    function invariant_I6_everyExecutedRebalanceWasChecked() public view {
        assertEq(h.curatorNonce(), handler.rebalances(), "I-6: nonce");
        assertEq(h.receiptCount(), handler.rebalances(), "I-6: receipts");
    }

    /// I-7: epoch counters never exceed the mandate, in the current epoch and every earlier one.
    function invariant_I7_epochCountersWithinTheMandate() public view {
        for (uint256 e; e <= h.currentEpoch(); e++) {
            EpochStats memory s = h.epochStats(e);
            assertLe(s.movedBps, 5000, "I-7: epochMovedBps");
            assertLe(s.rebalances, 4, "I-7: epochRebalances");
        }
    }

    /// Reachability of the random campaign, logged after each run (`-vv` shows it). The only asserted floor is one that
    /// chance cannot miss: a run with 12 or more rebalance calls executes at least one.
    function afterInvariant() public view {
        console2.log("rebalances / refusals", handler.rebalances(), handler.refusals());
        console2.log("settlements / positive", handler.settlements(), handler.positiveReceipts());
        console2.log("curator payments / fallbacks", handler.payments(), handler.fallbacks());
        console2.log("withdrawals / with open receipts", handler.withdrawals(), handler.withdrawalsOpenReceipts());
        console2.log(
            "withdrawals passive / silent curator", handler.withdrawalsPassive(), handler.withdrawalsSilentCurator()
        );
        console2.log("withdrawals feed dead / stale", handler.withdrawalsOracleDead(), handler.withdrawalsStale());
        console2.log("withdrawals out of band / deposits", handler.withdrawalsOutOfBand(), handler.deposits());
        if (handler.rebalances() + handler.refusals() >= 12) {
            assertGt(handler.rebalances(), 0, "I-6: the campaign executed no rebalance");
        }
    }

    /// A fixed script through it reaches rebalances, settlements, curator pay,
    /// the passive fallback and withdrawals with open receipts; every invariant holds at the end.
    function test_I1toI7_handlerReachesRebalanceSettlePayAndPassive() public {
        for (uint256 i; i < 120; i++) {
            uint256 seed = uint256(keccak256(abi.encode("mandate", i)));
            handler.rebalance(seed, true);
            handler.swap(i % 2 == 0, seed);
            handler.swap(i % 2 == 1, seed >> 7);
            handler.withdraw(seed, 1e15);
            if (i % 2 == 0) handler.settleReceipt(seed, true);
            if (i % 40 == 39) {
                handler.warpOnly(40 hours, 1);
                handler.warpOnly(40 hours, 1);
                handler.fallbackToPassive(i, i % 80 == 39);
                handler.redeployPassive(true);
            }
        }
        console2.log("rebalances / refusals", handler.rebalances(), handler.refusals());
        console2.log("settlements / payments", handler.settlements(), handler.payments());
        console2.log("fallbacks / redeploys", handler.fallbacks(), handler.redeploys());
        console2.log("withdrawals / with open receipts", handler.withdrawals(), handler.withdrawalsOpenReceipts());
        assertGt(handler.rebalances(), 10);
        assertGt(handler.settlements(), 5);
        assertGt(handler.payments(), 0);
        assertGt(handler.fallbacks(), 0);
        assertGt(handler.redeploys(), 0);
        assertGt(handler.withdrawalsOpenReceipts(), 0);
        invariant_I1_tokenBalancesEqualIdle();
        invariant_I2_storedLiquidityAndDustMatchThePool();
        invariant_I3_AC64_everyHoldersFullBalanceCanBeWithdrawn();
        invariant_I4_curatorGetsNoTokensAndSharesOnlyThroughCuratorPaid();
        invariant_I6_everyExecutedRebalanceWasChecked();
        invariant_I7_epochCountersWithinTheMandate();
    }

    /// AC-6.4 and U-18, all five sub-cases at once: open receipt, price pushed past the band, stale feed, reverting
    /// feed, silent curator and passive mode. The withdrawal succeeds and never calls the feed.
    function test_AC64_U18_withdrawalIgnoresPriceOracleCuratorAndReceipts() public {
        _move(255, 1, -600, 600, 3000);
        assertEq(h.openReceipts(), 1);
        vm.roll(block.number + 1);
        _swap(true, 100e18);
        (, int24 tick,,) = StateLibrary.getSlot0(manager, key.toId());
        assertLt(tick, -151, "AC-6.4: pool pushed past the band");
        _exitOne("AC-6.4: pushed price, open receipt");
        vm.warp(block.timestamp + 25 hours + 1);
        _exitOne("AC-6.4: stale feed");
        vm.warp(block.timestamp + 3 days);
        vm.roll(block.number + 1);
        h.fallbackToPassive();
        assertTrue(h.passive());
        _exitOne("U-18: silent curator, passive");
        vm.etch(MandateFixtures.ORACLE, address(new RevertingContract()).code);
        _exitOne("AC-6.4: reverting feed");
        assertEq(h.openReceipts(), 1);
    }

    /// I-3 against a hostile token (steering 25): every entry point re-entered from inside a withdrawal's token
    /// transfer is refused by the reentrancy guard, and the withdrawal still pays out with idle matching balances.
    function test_I1_I3_hostileTokenCannotReenterDuringAWithdrawal() public {
        address token = Currency.unwrap(currency0);
        vm.etch(token, address(new CallbackToken()).code);
        bytes[6] memory calls = [
            abi.encodeCall(MandateHook.withdraw, (1e18, 0, 0, address(this))),
            abi.encodeCall(MandateHook.deposit, (1e18, type(uint256).max, type(uint256).max, address(this))),
            abi.encodeCall(MandateHook.poke, ()),
            abi.encodeCall(MandateHook.settleReceipt, (1)),
            abi.encodeCall(MandateHook.fallbackToPassive, ()),
            abi.encodeCall(MandateHook.redeployPassive, ())
        ];
        for (uint256 i; i < calls.length; i++) {
            CallbackToken(token).arm(HOOK, calls[i]);
            h.withdraw(1e18, 0, 0, address(this));
            assertEq(CallbackToken(token).tries(), 1, "I-3: the token did not re-enter");
            assertEq(
                CallbackToken(token).refusal(),
                ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector,
                "I-3: re-entry was not refused by the guard"
            );
            invariant_I1_tokenBalancesEqualIdle();
        }
    }

    function _swap(bool zeroForOne, uint256 amount) internal {
        IERC20(Currency.unwrap(zeroForOne ? currency0 : currency1)).approve(address(swapRouter), type(uint256).max);
        swapRouter.swap(
            key,
            SwapParams(
                zeroForOne, -int256(amount), zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            ),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _exitOne(string memory what) internal {
        uint256 before = h.balanceOf(address(this));
        vm.startStateDiffRecording();
        h.withdraw(1e18, 0, 0, address(this));
        Vm.AccountAccess[] memory acc = vm.stopAndReturnStateDiff();
        for (uint256 i; i < acc.length; i++) {
            assertTrue(acc[i].account != MandateFixtures.ORACLE, "AC-6.4: the feed was read");
        }
        assertEq(h.balanceOf(address(this)), before - 1e18, what);
    }
}
