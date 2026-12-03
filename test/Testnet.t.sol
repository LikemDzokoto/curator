// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console} from "forge-std/Test.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolIdLibrary, PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MandateLens} from "../src/MandateLens.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";

/// Read-only fork checks of the Unichain Sepolia deployment (deployments/1301.json). Opt in with
/// TESTNET_RPC_URL=<a Unichain Sepolia RPC>; skipped otherwise, so the default run needs no network. The README
/// check runs always.
contract TestnetDeploymentTest is Test {
    using PoolIdLibrary for PoolKey;

    address internal constant FEED = 0xd9c93081210dFc33326B2af4C2c11848095E6a9a;
    address internal constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    /// The block holding `initialize` and the first deposit, before any swap.
    uint256 internal constant INIT_BLOCK = 69_441_240;

    function test_AC_4_10_readmeListsTheDeploymentFeed() public view {
        address aggregator = vm.parseJsonAddress(vm.readFile("./deployments/1301.json"), ".aggregator");
        assertEq(aggregator, FEED);
        _assertReadmeLists(aggregator);
    }

    function _assertReadmeLists(address oracle) internal view {
        assertTrue(vm.contains(vm.readFile("./README.md"), vm.toString(oracle)), "README does not list the oracle");
    }

    function test_AC_4_10_poolStartsAtTheRealFeedTick() public {
        string memory url = vm.envOr("TESTNET_RPC_URL", string(""));
        if (bytes(url).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(url, INIT_BLOCK);
        assertEq(block.chainid, 1301);

        string memory json = vm.readFile("./deployments/1301.json");
        MandateHook hook = MandateHook(vm.parseJsonAddress(json, ".hook"));
        MandateLens lens = MandateLens(vm.parseJsonAddress(json, ".lens"));
        assertEq(vm.parseJsonAddress(json, ".aggregator"), FEED);
        assertEq(vm.parseJsonAddress(json, ".poolManager"), POOL_MANAGER);
        assertEq(address(hook.poolManager()), POOL_MANAGER);
        assertEq(hook.mandate().oracle, FEED, "mandate oracle");
        _assertReadmeLists(hook.mandate().oracle);
        assertEq(hook.mandate().perfFeeBps, 0, "curator pay disabled");
        assertEq(uint160(address(hook)) & 0x3FFF, 0x28A0, "permission bits");
        assertGt(hook.totalSupply(), 0, "first deposit");

        (, int24 poolTick,,) = StateLibrary.getSlot0(IPoolManager(POOL_MANAGER), hook.poolKey().toId());
        int24 oracleTick = lens.oracleTick();
        assertApproxEqAbs(int256(poolTick), int256(oracleTick), 150, "pool vs oracle tick");

        (, int256 answer,, uint256 updatedAt,) = AggregatorV3Interface(FEED).latestRoundData();
        assertGt(answer, 0);
        assertLt(block.timestamp - updatedAt, 25 hours, "feed fresh");
        console.log("pool tick", vm.toString(int256(poolTick)));
        console.log("oracle tick", vm.toString(int256(oracleTick)));
        console.log("feed decimals / answer", AggregatorV3Interface(FEED).decimals(), uint256(answer));
        console.log("feed updatedAt / block time", updatedAt, block.timestamp);
    }
}
