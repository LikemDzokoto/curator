// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../../src/MandateHook.sol";
import {VaultTestBase} from "../utils/VaultTestBase.sol";
import {MandateFixtures} from "../utils/MandateFixtures.sol";
import {MockV3Aggregator} from "../utils/MockV3Aggregator.sol";
import {RevertingContract} from "../utils/BadFeeds.sol";

/// @notice Random sequence of deposits, withdrawals, swaps, stale or dead oracles and time passing.
contract WithdrawHandler is Test {
    MandateHook public immutable vault;
    PoolSwapTest public immutable router;
    PoolKey public key;
    address[3] public actors = [address(0xA1), address(0xA2), address(0xA3)];
    uint256 public withdrawals;
    uint256 public deposits;

    constructor(MandateHook v, PoolSwapTest r, PoolKey memory k) {
        vault = v;
        router = r;
        key = k;
        IERC20(Currency.unwrap(k.currency0)).approve(address(r), type(uint256).max);
        IERC20(Currency.unwrap(k.currency1)).approve(address(r), type(uint256).max);
    }

    function deposit(uint256 who, uint256 shares) external {
        address a = actors[who % 3];
        shares = bound(shares, 1, vault.totalSupply());
        vm.prank(a);
        try vault.deposit(shares, type(uint256).max, type(uint256).max, a) {
            deposits++;
        } catch {}
    }

    function withdraw(uint256 who, uint256 shares) external {
        address a = actors[who % 3];
        uint256 bal = vault.balanceOf(a);
        if (bal == 0) return;
        shares = bound(shares, 1, bal);
        vm.prank(a);
        vault.withdraw(shares, 0, 0, a); // a revert here fails the run: withdrawals are never blocked
        withdrawals++;
    }

    function transferShares(uint256 from, uint256 to, uint256 amount) external {
        address a = actors[from % 3];
        uint256 bal = vault.balanceOf(a);
        if (bal == 0) return;
        vm.prank(a);
        vault.transfer(actors[to % 3], bound(amount, 1, bal));
    }

    function swap(bool zeroForOne, uint256 amount) external {
        uint128 liq = StateLibrary.getLiquidity(vault.poolManager(), key.toId());
        if (liq < 1e6) return;
        amount = bound(amount, 1, uint256(liq) / 20 + 1);
        try router.swap(
            key,
            SwapParams(zeroForOne, -int256(amount), zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        ) {} catch {}
    }

    function passTime(uint256 secs, uint256 blocks) external {
        vm.warp(block.timestamp + bound(secs, 0, 40 hours));
        vm.roll(block.number + bound(blocks, 0, 3));
    }

    function killOracle() external {
        vm.etch(MandateFixtures.ORACLE, address(new RevertingContract()).code);
    }
}

/// I-3 (ghost style): in every reachable state, every holder's full balance could be withdrawn right now.
contract MandateWithdrawInvariantTest is VaultTestBase {
    WithdrawHandler handler;

    function setUp() public {
        _setUpVault();
        vm.roll(100);
        vm.warp(1_000_000);
        MockV3Aggregator(MandateFixtures.ORACLE).updateAnswer(1e8);
        address[3] memory actors = [address(0xA1), address(0xA2), address(0xA3)];
        for (uint256 i; i < 3; i++) {
            IERC20(Currency.unwrap(currency0)).transfer(actors[i], 1e27);
            IERC20(Currency.unwrap(currency1)).transfer(actors[i], 1e27);
            vm.startPrank(actors[i]);
            IERC20(Currency.unwrap(currency0)).approve(HOOK, type(uint256).max);
            IERC20(Currency.unwrap(currency1)).approve(HOOK, type(uint256).max);
            vm.stopPrank();
        }
        vm.prank(actors[0]);
        vault.depositInitial(1000e18, 1000e18, actors[0]);
        vault.fundIdle(5000e18, 5000e18);
        vault.addToSlot(1, -600, 600, 1e21);
        vault.addToSlot(2, 600, 1800, 1e21); // above the price: token0 only
        IERC20(Currency.unwrap(currency0)).transfer(address(this), 0);
        handler = new WithdrawHandler(vault, swapRouter, key);
        IERC20(Currency.unwrap(currency0)).transfer(address(handler), 1e27);
        IERC20(Currency.unwrap(currency1)).transfer(address(handler), 1e27);
        targetContract(address(handler));
    }

    /// Ghost check: for each holder, withdrawing the whole balance succeeds from the current state. The state is
    /// restored afterwards so the run goes on.
    function invariant_I3_everyHoldersFullBalanceCanBeWithdrawn() public {
        for (uint256 i; i < 3; i++) {
            address a = handler.actors(i);
            uint256 bal = vault.balanceOf(a);
            if (bal == 0) continue;
            uint256 snap = vm.snapshotState();
            vm.prank(a);
            (bool ok,) = address(vault).call(abi.encodeCall(MandateHook.withdraw, (bal, 0, 0, a)));
            assertTrue(ok, "a holder's full balance could not be withdrawn");
            vm.revertToState(snap);
        }
    }

    function invariant_I3_idleAlwaysEqualsTheHookBalances() public view {
        assertEq(IERC20(Currency.unwrap(currency0)).balanceOf(HOOK), vault.idle0());
        assertEq(IERC20(Currency.unwrap(currency1)).balanceOf(HOOK), vault.idle1());
    }

    function invariant_I3_deadSharesAreNeverWithdrawn() public view {
        assertGe(vault.totalSupply(), vault.MIN_SHARES());
        assertEq(vault.balanceOf(address(0xdead)), vault.MIN_SHARES());
    }
}
