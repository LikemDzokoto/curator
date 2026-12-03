// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MandateLens} from "../src/MandateLens.sol";
import {Rebalance, Slot, Receipt as DecisionReceipt} from "../src/libraries/MandateTypes.sol";
import {BoundsCheck} from "../src/libraries/BoundsCheck.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";
import {Deploy} from "./Deploy.s.sol";
import {DemoRouter} from "./DemoRouter.sol";
import {MandateMockToken} from "./mocks/MandateMockToken.sol";

/// @title Demo
/// @notice The whole Mandate flow against the real hook and PoolManager: deposit, a curator-signed rebalance, two
/// refusals, a good and a bad Decision Receipt, one left open, and a partial withdrawal.
///
/// `run()` (`forge script script/Demo.s.sol`) plays it in one go on the script's own EVM, warping time. Nothing is sent.
/// A real chain cannot be warped from inside a broadcast, so the same steps are also five entry points, in this order:
/// `start()`, (an hour) `push()`, `pushed()`, `turn()`, (an hour) `finish()`. `script/demo-anvil.sh` broadcasts them to a
/// local anvil, moving anvil's clock between them; on testnet the operator waits the hour instead (the mandate's
/// 1 hour rebalance interval and receipt window). Inside each phase the price-guarded actions come before the swaps.
///
/// The script never writes to the oracle: the price guard refusal comes from a real swap that moves the pool.
contract Demo is Deploy {
    using PoolIdLibrary for PoolKey;

    /// anvil's published development mnemonic (public, worthless): account 0 deploys, account 1 is the curator.
    string internal constant ANVIL_MNEMONIC = "test test test test test test test test test test test junk";
    /// Ticks the push moves the pool away from the oracle: above the mandate's 150-tick band.
    int24 internal constant PUSH_TICKS = 200;
    /// Ticks each side of the round trip that earns fees: inside the band.
    int24 internal constant FLOW_TICKS = 100;
    /// Upper bound on a demo swap's input; the price limit stops it long before.
    uint256 internal constant MAX_IN = 1e30;

    MandateHook public hook;
    MandateLens public lens;
    DemoRouter public router;
    address public usdc;
    address public weth;
    address public aggregator;

    uint256 internal pk;
    uint256 internal curatorKey;

    // What the flow saw, for the log and the test.
    uint256 public shiftAttempted;
    uint256 public bandAttempted;
    uint256 public budgetAttempted;
    uint256 public movedBpsFloor;
    uint256 public movedBpsContract;
    uint256 public sharesWithdrawn;

    // ---- entry points ----

    /// @notice The whole flow in one simulated run. Refuses to broadcast: the warps would not reach the chain.
    function run() external override {
        require(
            !vm.isContext(VmSafe.ForgeContext.ScriptBroadcast) && !vm.isContext(VmSafe.ForgeContext.ScriptResume),
            "Demo: run() warps time; to broadcast use script/demo-anvil.sh"
        );
        require(block.chainid == 31337, "Demo: run() is for chain 31337");
        _keys();
        _deployAndDeposit();
        _start();
        _warp(1 hours + 1);
        _push();
        vm.roll(block.number + 1);
        _pushed();
        vm.roll(block.number + 1);
        _turn();
        _warp(1 hours + 1);
        _finish();
    }

    /// @notice Phase 1. Anvil: deploys everything, initializes the pool and deposits straight after. Elsewhere: uses the
    /// existing `deployments/<chainId>.json` and deposits if the vault is empty. Opens receipt 1.
    function start() external {
        _keys();
        if (block.chainid == 31337) {
            uint256 startBlock = block.number;
            Deployment memory d = _deployAndDeposit();
            _write(d, startBlock);
        } else {
            _loadDeployment();
            vm.startBroadcast(pk);
            router = new DemoRouter(hook.poolManager());
            _approve(address(router));
            if (hook.totalSupply() == 0) {
                _approve(address(hook));
                _deposit();
            }
            vm.stopBroadcast();
        }
        string memory json = vm.serializeAddress("demo", "demoRouter", address(router));
        vm.writeJson(json, _demoPath());
        _start();
    }

    /// @notice Phase 2, at least an hour after `start`: a real swap more than 150 ticks away from the oracle.
    function push() external {
        _load();
        _push();
    }

    /// @notice Phase 3, in a later block: the rebalance is refused `PriceOutOfBand`; then the price is swapped back.
    function pushed() external {
        _load();
        _pushed();
    }

    /// @notice Phase 4: settle receipt 1 (good), show the budget refusal, open receipt 2 (bad), trade.
    function turn() external {
        _load();
        _turn();
    }

    /// @notice Phase 5, at least an hour after `turn`: settle receipt 2, open receipt 3 and leave it, withdraw a part.
    function finish() external {
        _load();
        _finish();
    }

    /// @notice Off anvil only, when the market has moved between two phases: swap the pool back to the oracle price, so
    /// the guard passes again. It moves the pool, never the oracle.
    function realign() external {
        _load();
        _swapTo(TickMath.getSqrtPriceAtTick(lens.oracleTick()));
    }

    // ---- the steps ----

    function _start() internal {
        console.log("== 2. curator-signed rebalance: 25% of idle into slot 1 around the oracle price");
        int24 base = _base();
        uint256 navBefore = lens.nav();
        uint256 id = _execute(_intent(BoundsCheck.IDLE, 1, base - 300, base + 300, 2500));
        _logRounding(id, navBefore);

        console.log("== 3. out of bounds: shift the range centre by 1230 ticks (limit 1200)");
        bytes memory err = _refused(_intent(1, 2, base + 900, base + 1560, 10_000), MandateHook.ShiftTooLarge.selector);
        (, shiftAttempted) = abi.decode(err, (uint24, uint256));
        console.log("refused: ShiftTooLarge, limit 1200, attempted", shiftAttempted);

        console.log("== swaps through the pool: +100 ticks, -100 ticks, back (receipt 1 earns fees)");
        _roundTrip();
    }

    function _push() internal {
        console.log("== 4. a real swap moves the pool more than 150 ticks from the oracle");
        int24 oracle = lens.oracleTick();
        _swapTo(TickMath.getSqrtPriceAtTick(oracle + PUSH_TICKS));
        console.log("oracle tick:", vm.toString(int256(oracle)));
        console.log("pool tick:  ", vm.toString(int256(_spotTick())));
    }

    function _pushed() internal {
        // The pending transaction lands in a later block than the swap.
        vm.roll(block.number + 1);
        console.log("== 5. rebalance in the next block");
        int24 base = _base();
        bytes memory err = _refused(_intent(1, 2, base - 360, base + 360, 10_000), PriceGuard.PriceOutOfBand.selector);
        (uint24 attempted, uint24 limit) = abi.decode(err, (uint24, uint24));
        bandAttempted = attempted;
        console.log("refused: PriceOutOfBand, ticks apart / limit", attempted, limit);
        console.log("== swap back to the oracle price");
        _swapTo(TickMath.getSqrtPriceAtTick(lens.oracleTick()));
    }

    function _turn() internal {
        console.log("== 6. settle receipt 1 (the good rebalance)");
        int256 good = _settle(hook.receiptCount());
        _expect(good > 0, "Demo: receipt 1 should be positive");

        console.log("== 7. over the daily budget: move all of idle");
        int24 base = _base();
        bytes memory err = _refused(
            _intent(BoundsCheck.IDLE, 2, base - 300, base + 300, 10_000), MandateHook.MoveBudgetExceeded.selector
        );
        (, budgetAttempted) = abi.decode(err, (uint16, uint256));
        console.log("refused: MoveBudgetExceeded, limit 5000 bps, attempted (rounded up)", budgetAttempted);

        console.log("== 8. the bad rebalance: all of slot 1 to a range above the price, where nothing trades");
        Slot memory s = hook.slotAt(1);
        int24 centre = (s.tickLower + s.tickUpper) / 2;
        _execute(_intent(1, 2, centre + 900, centre + 1500, 10_000));
        console.log("== swaps through the pool: the old range would have earned these fees");
        _roundTrip();
    }

    function _finish() internal {
        console.log("== 9. settle receipt 2 (the bad rebalance)");
        int256 bad = _settle(hook.receiptCount());
        _expect(bad < 0, "Demo: receipt 2 should be negative");

        console.log("== 10. one more rebalance, left open");
        int24 base = _base();
        uint256 open = _execute(_intent(BoundsCheck.IDLE, 1, base - 300, base + 300, 500));

        console.log("== 11. withdraw 10% of the depositor's shares (never all: only dead shares would remain)");
        address depositor = vm.addr(pk);
        sharesWithdrawn = hook.balanceOf(depositor) / 10;
        vm.startBroadcast(pk);
        (uint256 out0, uint256 out1) = hook.withdraw(sharesWithdrawn, 0, 0, depositor);
        vm.stopBroadcast();
        console.log("shares burned", sharesWithdrawn);
        console.log("received currency0 / currency1 (raw units)", out0, out1);

        console.log("== state left for the frontend");
        console.log("receipts / open", hook.receiptCount(), hook.openReceipts());
        console.log("open receipt id", open);
        console.log("cumulative receipts:", vm.toString(hook.cumulativeReceipts()));
        console.log("high-water mark:    ", vm.toString(hook.highWater()));
        console.log("curator pay is disabled on this deployment (perfFeeBps):", hook.mandate().perfFeeBps);
        _expect(hook.openReceipts() == 1, "Demo: one receipt should be open");
        _expect(hook.cumulativeReceipts() < hook.highWater(), "Demo: cumulative should be below the high-water mark");
    }

    /// @dev An outcome the local chain guarantees. On a public chain the real market decides it, so it is only logged:
    /// aborting there would waste the hour already waited.
    function _expect(bool ok, string memory what) internal view {
        if (block.chainid == 31337) require(ok, what);
        else if (!ok) console.log("NOT AS ON ANVIL:", what);
    }

    // ---- setup ----

    function _keys() internal {
        bool local = block.chainid == 31337;
        pk = local ? vm.envOr("PRIVATE_KEY", vm.deriveKey(ANVIL_MNEMONIC, 0)) : vm.envUint("PRIVATE_KEY");
        // Off anvil the curator defaults to the deployer.
        curatorKey = vm.envOr("CURATOR_KEY", local ? vm.deriveKey(ANVIL_MNEMONIC, 1) : pk);
    }

    function _deployAndDeposit() internal returns (Deployment memory d) {
        console.log("== 1. deploy, initialize the pool and make the first deposit");
        address deployer = vm.addr(pk);
        vm.startBroadcast(pk);
        MandateMockToken u = new MandateMockToken("Mock USDC", "mUSDC", 6);
        MandateMockToken w = new MandateMockToken("Mock WETH", "mWETH", 18);
        u.mint(deployer, 10_000_000e6);
        w.mint(deployer, 10_000e18);
        (usdc, weth) = (address(u), address(w));
        d = deployAll(deployer, vm.addr(curatorKey), usdc, weth);
        lens = MandateLens(d.lens);
        aggregator = d.aggregator;
        _deposit(); // the transaction right after `initialize` (the first deposit is permissionless)
        router = new DemoRouter(IPoolManager(d.poolManager));
        _approve(address(router));
        vm.stopBroadcast();
    }

    /// @dev Approvals go in before `initialize`, so nothing sits between it and the first deposit.
    function _beforePoolInit(Deployment memory d) internal override {
        hook = MandateHook(d.hook);
        _approve(d.hook);
    }

    function _approve(address spender) internal {
        IERC20(usdc).approve(spender, type(uint256).max);
        IERC20(weth).approve(spender, type(uint256).max);
    }

    /// @dev DEMO_WETH of WETH (default 10 on anvil, 0.02 elsewhere) and the USDC it is worth at the feed's price.
    function _deposit() internal {
        uint256 w = vm.envOr("DEMO_WETH", block.chainid == 31337 ? uint256(10e18) : uint256(0.02e18));
        (, int256 answer,,,) = AggregatorV3Interface(aggregator).latestRoundData();
        require(answer > 0, "Demo: bad feed answer");
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 u = FullMath.mulDiv(
            w,
            uint256(answer) * 10 ** IERC20Metadata(usdc).decimals(),
            10 ** (uint256(AggregatorV3Interface(aggregator).decimals()) + IERC20Metadata(weth).decimals())
        );
        (uint256 a0, uint256 a1) = usdc < weth ? (u, w) : (w, u);
        uint256 shares = hook.depositInitial(a0, a1, vm.addr(pk));
        console.log("deposited WETH / USDC (raw units)", w, u);
        console.log("shares minted", shares);
    }

    function _load() internal {
        _keys();
        _loadDeployment();
        router = DemoRouter(vm.parseJsonAddress(vm.readFile(_demoPath()), ".demoRouter"));
    }

    function _loadDeployment() internal {
        string memory json = vm.readFile(string.concat("./deployments/", vm.toString(block.chainid), ".json"));
        hook = MandateHook(vm.parseJsonAddress(json, ".hook"));
        lens = MandateLens(vm.parseJsonAddress(json, ".lens"));
        usdc = vm.parseJsonAddress(json, ".usdc");
        weth = vm.parseJsonAddress(json, ".weth");
        aggregator = vm.parseJsonAddress(json, ".aggregator");
        require(hook.mandate().curator == vm.addr(curatorKey), "Demo: CURATOR_KEY is not this vault's curator");
    }

    function _demoPath() internal view returns (string memory) {
        return string.concat("./deployments/", vm.toString(block.chainid), ".demo.json");
    }

    // ---- actions ----

    /// @dev The oracle tick rounded down to the tick spacing.
    function _base() internal view returns (int24) {
        int24 t = lens.oracleTick();
        int24 c = t / TICK_SPACING;
        if (t < 0 && t % TICK_SPACING != 0) c--;
        return c * TICK_SPACING;
    }

    function _intent(uint8 from, uint8 to, int24 lower, int24 upper, uint16 bps)
        internal
        view
        returns (Rebalance memory)
    {
        return Rebalance(from, to, lower, upper, bps, hook.curatorNonce(), uint64(block.timestamp + 1 days));
    }

    function _sign(Rebalance memory r) internal view returns (bytes memory) {
        (uint8 v, bytes32 rs, bytes32 s) = vm.sign(curatorKey, hook.hashRebalance(r));
        return abi.encodePacked(rs, s, v);
    }

    /// @dev The curator signs off chain; the deployer, as executor, sends it.
    function _execute(Rebalance memory r) internal returns (uint256 id) {
        bytes memory sig = _sign(r);
        vm.startBroadcast(pk);
        id = hook.executeRebalance(r, sig);
        vm.stopBroadcast();
        console.log("executed; receipt id", id);
        console.log("  range lower:", vm.toString(int256(r.tickLower)));
        console.log("  range upper:", vm.toString(int256(r.tickUpper)));
        console.log("  epoch moved bps so far", hook.epochStats(hook.currentEpoch()).movedBps);
    }

    /// @dev A validly signed intent the hook must refuse. Called outside the broadcast: it is simulated against the
    /// chain's current state and never sent. Returns the error's arguments.
    function _refused(Rebalance memory r, bytes4 expected) internal returns (bytes memory args) {
        bytes memory sig = _sign(r);
        try hook.executeRebalance(r, sig) {
            revert("Demo: the hook should have refused");
        } catch (bytes memory err) {
            require(err.length >= 4 && bytes4(err) == expected, "Demo: refused with another error");
            args = new bytes(err.length - 4);
            for (uint256 i; i < args.length; i++) {
                args[i] = err[i + 4];
            }
        }
    }

    /// @dev Moved bps of the first move, worked out from its receipt: the contract rounds UP (the spec says floor), so
    /// it fails closed.
    function _logRounding(uint256 id, uint256 navBefore) internal {
        DecisionReceipt memory rc = hook.receipts(id);
        uint256 sqrtP = TickMath.getSqrtPriceAtTick(hook.openTick());
        uint256 moved = FullMath.mulDiv(FullMath.mulDiv(rc.idleOld0, sqrtP, 1 << 96), sqrtP, 1 << 96) + rc.idleOld1;
        movedBpsFloor = moved * 10_000 / navBefore;
        movedBpsContract = hook.epochStats(hook.currentEpoch()).movedBps;
        require(movedBpsContract == FullMath.mulDivRoundingUp(moved, 10_000, navBefore), "Demo: bps rounding");
        console.log("  value moved / NAV before (token1 raw units)", moved, navBefore);
        console.log("  moved bps: floor / contract (rounds UP)", movedBpsFloor, movedBpsContract);
    }

    function _settle(uint256 id) internal returns (int256 value) {
        vm.startBroadcast(pk);
        value = hook.settleReceipt(id);
        vm.stopBroadcast();
        console.log("settled receipt", id);
        console.log("  receipt value (token1 raw units):", vm.toString(value));
        console.log("  cumulative receipts:             ", vm.toString(hook.cumulativeReceipts()));
        console.log("  high-water mark:                 ", vm.toString(hook.highWater()));
    }

    function _spot() internal view returns (uint160 sqrtP) {
        (sqrtP,,,) = StateLibrary.getSlot0(hook.poolManager(), hook.poolKey().toId());
    }

    function _spotTick() internal view returns (int24 tick) {
        (, tick,,) = StateLibrary.getSlot0(hook.poolManager(), hook.poolKey().toId());
    }

    function _swapTo(uint160 target) internal {
        uint160 spot = _spot();
        if (spot == target) return;
        PoolKey memory key = hook.poolKey();
        vm.startBroadcast(pk);
        router.swap(key, target < spot, MAX_IN, target);
        vm.stopBroadcast();
    }

    function _roundTrip() internal {
        uint160 from = _spot();
        int24 tick = _spotTick();
        _swapTo(TickMath.getSqrtPriceAtTick(tick + FLOW_TICKS));
        _swapTo(TickMath.getSqrtPriceAtTick(tick - FLOW_TICKS));
        _swapTo(from);
        console.log("pool tick back at:", vm.toString(int256(_spotTick())));
    }

    function _warp(uint256 secs) internal {
        vm.warp(block.timestamp + secs);
        vm.roll(block.number + 1);
        console.log("== time warped (seconds)", secs);
    }
}
