// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate, Rebalance} from "../src/libraries/MandateTypes.sol";
import {HookedPoolBase} from "./utils/HookedPoolBase.sol";
import {MandateFixtures} from "./utils/MandateFixtures.sol";
import {MockV3Aggregator} from "./utils/MockV3Aggregator.sol";

/// AC-8.5: the scenario behind the committed gas table (docs/gas.txt). The hook is deployed with CREATE2 at a
/// mined address, not etched with deployCodeTo, so that `forge test --gas-report` attributes its calls.
///   forge test --match-contract MandateGasTest --gas-report
contract MandateGasTest is HookedPoolBase {
    uint256 constant CURATOR_KEY = 0xC0DE;

    function test_gas_AC85_depositRebalanceSwapSettleWithdraw() public {
        vm.chainId(31337);
        vm.roll(100);
        vm.warp(1_700_000_000);
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        deployCodeTo("MockV3Aggregator.sol", abi.encode(uint8(8), int256(1e8)), MandateFixtures.ORACLE);

        Mandate memory m = MandateFixtures.defaultMandate();
        m.curator = vm.addr(CURATOR_KEY);
        bytes memory args = abi.encode(IPoolManager(address(manager)), m, address(this));
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
                | Hooks.BEFORE_DONATE_FLAG
        );
        (address mined, bytes32 salt) = HookMiner.find(address(this), flags, type(MandateHook).creationCode, args);
        MandateHook h = new MandateHook{salt: salt}(IPoolManager(address(manager)), m, address(this));
        assertEq(address(h), mined);

        IERC20(Currency.unwrap(currency0)).approve(mined, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(mined, type(uint256).max);
        key = PoolKey(currency0, currency1, FEE, SPACING, IHooks(mined));
        manager.initialize(key, TickMath.getSqrtPriceAtTick(0));
        h.depositInitial(1000e18, 1000e18, address(this));

        vm.roll(101);
        h.deposit(100e18, type(uint256).max, type(uint256).max, address(this));

        vm.roll(102);
        // From IDLE into slot 1, which opens receipt 1.
        Rebalance memory r =
            Rebalance(255, 1, -600, 600, 5000, h.curatorNonce(), uint64(block.timestamp + 7 days));
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(CURATOR_KEY, h.hashRebalance(r));
        h.executeRebalance(r, abi.encodePacked(rr, s, v));

        vm.roll(103);
        swapRouter.swap(
            key,
            SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );

        vm.roll(104);
        vm.warp(block.timestamp + 1 hours);
        MockV3Aggregator(MandateFixtures.ORACLE).updateAnswer(1e8);
        h.settleReceipt(1);

        vm.roll(105);
        h.withdraw(h.balanceOf(address(this)) / 4, 0, 0, address(this));
    }
}
