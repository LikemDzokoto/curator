// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console} from "forge-std/Test.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {Mandate} from "../src/libraries/MandateTypes.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {MandateLens} from "../src/MandateLens.sol";

interface IERC20Dec {
    function decimals() external view returns (uint8);
}

/// Runs the deploy script's own logic on the test EVM, for both token orders.
contract DeployTest is Test {
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    // Outside a broadcast the script contract itself sends the calls, so it is the initializer.
    address INITIALIZER;
    address constant CURATOR = address(0xC0FFEE);
    // Token addresses chosen so each order is covered.
    address constant LOW = address(0x1000);
    address constant HIGH = address(0x9000);

    Deploy script;

    function setUp() public {
        vm.warp(1_700_000_000);
        script = new Deploy();
        INITIALIZER = address(script);
    }

    function _token(address at, string memory sym, uint8 dec) internal {
        deployCodeTo("MandateMockToken.sol:MandateMockToken", abi.encode(sym, sym, dec), at);
    }

    /// usdcFirst: the 6-decimals token sorts below WETH, so it is currency0.
    function _run(bool usdcFirst) internal returns (Deploy.Deployment memory d) {
        (address usdc, address weth) = usdcFirst ? (LOW, HIGH) : (HIGH, LOW);
        _token(usdc, "mUSDC", 6);
        _token(weth, "mWETH", 18);
        d = script.deployAll(INITIALIZER, CURATOR, usdc, weth);
    }

    function test_deploy_hookAddressIsTheMinedOneWithFlags0x28A0() public {
        Deploy.Deployment memory d = _run(true);
        Mandate memory m = script.defaultMandate(CURATOR, d.aggregator, d.oracleInverted);
        bytes memory args = abi.encode(IPoolManager(d.poolManager), m, INITIALIZER);
        bytes32 initHash = keccak256(abi.encodePacked(type(MandateHook).creationCode, args));
        address expected = address(
            uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), CREATE2_DEPLOYER, d.salt, initHash))))
        );
        assertEq(d.hook, expected, "hook is at the CREATE2 address of the mined salt");
        assertGt(d.hook.code.length, 0);
        assertEq(uint160(d.hook) & Hooks.ALL_HOOK_MASK, 0x28A0, "low 14 bits are the permission flags");
        console.log("hook", d.hook);
        console.log("salt", uint256(d.salt));
    }

    function test_deploy_mandateIsTheDefaultOne() public {
        Deploy.Deployment memory d = _run(true);
        Mandate memory m = MandateHook(d.hook).mandate();
        assertEq(m.curator, CURATOR);
        assertEq(m.oracle, d.aggregator);
        assertEq(m.floorBps, 2000);
        assertEq(m.maxTickShift, 1200);
        assertEq(m.priceBandTicks, 150);
        assertEq(m.oracleMaxAge, 25 hours);
        assertEq(m.tickSpacing, 60);
        assertEq(MandateHook(d.hook).initializer(), INITIALIZER);
    }

    /// ADR-0011: the fee budget can be manufactured by fee recycling, so the deployment ships with curator pay off.
    function test_deploy_ADR0011_curatorPayIsDisabled() public {
        Deploy.Deployment memory d = _run(true);
        assertEq(MandateHook(d.hook).mandate().perfFeeBps, 0, "ADR-0011: the deployed mandate pays no performance fee");
    }

    function test_deploy_poolIsBoundAndNearTheOracleTick_usdcFirst() public {
        _checkPool(_run(true));
    }

    function test_deploy_poolIsBoundAndNearTheOracleTick_wethFirst() public {
        _checkPool(_run(false));
    }

    function _checkPool(Deploy.Deployment memory d) internal view {
        MandateHook hook = MandateHook(d.hook);
        assertTrue(hook.bound(), "hook bound to the pool");
        PoolKey memory k = hook.poolKey();
        assertEq(Currency.unwrap(k.currency0), Currency.unwrap(d.currency0));
        assertEq(Currency.unwrap(k.currency1), Currency.unwrap(d.currency1));
        assertEq(k.fee, 3000);
        assertEq(k.tickSpacing, 60);
        assertEq(address(k.hooks), d.hook);

        (uint160 sqrtPrice, int24 tick,,) = StateLibrary.getSlot0(IPoolManager(d.poolManager), d.poolId);
        assertGt(sqrtPrice, 0, "pool initialized");
        int24 oracle = MandateLens(d.lens).oracleTick();
        int256 diff = int256(tick) - int256(oracle);
        if (diff < 0) diff = -diff;
        assertLe(uint256(diff), 150, "pool within the price band of the oracle");
    }

    /// Hard-coded literal, independent of the library's maths: 2500 USD per ETH with 6 and 18 decimals is
    /// a raw price of 4e8 (USDC is currency0) or 2.5e-9 (WETH is currency0); ln(price) / ln(1.0001) is about
    /// +198,0xx and -198,0xx.
    function test_deploy_poolTickMatchesHardCodedLiteralForBothOrders() public {
        Deploy.Deployment memory a = _run(true);
        assertGt(a.poolTick, 198_000, "USDC first: tick is positive, about +198k");
        assertLt(a.poolTick, 198_200);

        Deploy.Deployment memory b = _run(false);
        assertLt(b.poolTick, -198_000, "WETH first: tick is negative, about -198k");
        assertGt(b.poolTick, -198_200);
    }

    function test_deploy_oracleInvertedFollowsTokenOrder() public {
        Deploy.Deployment memory a = _run(true);
        assertTrue(a.oracleInverted, "USDC is currency0: the feed quotes token0 per token1");
        assertTrue(MandateHook(a.hook).mandate().oracleInverted);
        assertEq(IERC20Dec(Currency.unwrap(a.currency0)).decimals(), 6);

        Deploy.Deployment memory b = _run(false);
        assertFalse(b.oracleInverted, "WETH is currency0: the feed quotes token1 per token0");
        assertFalse(MandateHook(b.hook).mandate().oracleInverted);
        assertEq(IERC20Dec(Currency.unwrap(b.currency0)).decimals(), 18);
    }

    /// The opposite flag lands hundreds of thousands of ticks away, so the flag and the library convention
    /// agree only one way, for both token orders.
    function test_deploy_wrongInversionWouldBeFarFromThePool() public {
        for (uint256 i = 0; i < 2; i++) {
            Deploy.Deployment memory d = _run(i == 0);
            uint8 d0 = IERC20Dec(Currency.unwrap(d.currency0)).decimals();
            uint8 d1 = IERC20Dec(Currency.unwrap(d.currency1)).decimals();
            int24 right = PriceGuard.tickFromAnswer(2500e8, 8, d0, d1, d.oracleInverted);
            int24 wrong = PriceGuard.tickFromAnswer(2500e8, 8, d0, d1, !d.oracleInverted);
            assertEq(right, d.poolTick, "initial tick is the library's tick for the script's flag");
            int256 gap = int256(wrong) - int256(d.poolTick);
            if (gap < 0) gap = -gap;
            assertGt(uint256(gap), 100_000, "the other flag is far from the pool");
        }
    }
}
