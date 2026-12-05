// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console} from "forge-std/Script.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";
import {MockV3Aggregator} from "../test/utils/MockV3Aggregator.sol";
import {Deploy} from "./Deploy.s.sol";
import {DemoRouter} from "./DemoRouter.sol";
import {CuratorAccount} from "./curator/CuratorAccount.sol";
import {MandateMockToken} from "./mocks/MandateMockToken.sol";

/// @title DeployCuratorVaultsLocal
/// @notice The local (anvil, chain 31337) twin of DeployCuratorVaults: one PoolManager, mock USDC and mock WETH, a mock
/// ETH/USD feed, and one vault and pool per curator (the AI agent and the simple rule), each with its own
/// CuratorAccount. Writes deployments/31337-agent.json, 31337-rule.json and 31337-router.json.
/// Env: PRIVATE_KEY (deployer, operator, first depositor), ALPHA_SIGNER, RULE_SIGNER, KEEPER.
contract DeployCuratorVaultsLocal is Deploy {
    string private _path;
    // Shared by both vaults; in storage to keep run() under the stack limit.
    address private _pm;
    address private _feed;
    address private _usdc;
    address private _weth;

    function run() external override {
        require(block.chainid == 31337, "DeployCuratorVaultsLocal: anvil only (chain 31337)");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        address agentSigner = vm.envAddress("ALPHA_SIGNER");
        address ruleSigner = vm.envAddress("RULE_SIGNER");
        address keeper = vm.envAddress("KEEPER");
        require(agentSigner != deployer && ruleSigner != deployer, "a curator signer must not be the deployer");
        require(agentSigner != ruleSigner, "the two curators need different signers");
        require(keeper != agentSigner && keeper != ruleSigner, "the keeper must not be a curator signer");
        uint256 w = vm.envOr("FIRST_DEPOSIT_WEI", uint256(10 ether));
        uint256 startBlock = block.number;

        vm.startBroadcast(pk);
        MandateMockToken usdc = new MandateMockToken("Mock USDC", "mUSDC", 6);
        MandateMockToken weth = new MandateMockToken("Mock WETH", "mWETH", 18);
        usdc.mint(deployer, 10_000_000e6);
        weth.mint(deployer, 10_000e18);
        _usdc = address(usdc);
        _weth = address(weth);
        _pm = address(new PoolManager(deployer));
        _feed = address(new MockV3Aggregator(FEED_DECIMALS, MOCK_ETH_USD));
        Deployment memory agent = _curatorVault(agentSigner, keeper, deployer, w);
        Deployment memory rule = _curatorVault(ruleSigner, keeper, deployer, w);
        address router = address(new DemoRouter(IPoolManager(_pm)));
        vm.stopBroadcast();

        _path = "./deployments/31337-agent.json";
        _write(agent, startBlock);
        _path = "./deployments/31337-rule.json";
        _write(rule, startBlock);
        vm.writeJson(vm.serializeAddress("router", "router", router), "./deployments/31337-router.json");
        console.log("feed", _feed);
    }

    function _curatorVault(address signer, address keeper, address deployer, uint256 w)
        private
        returns (Deployment memory d)
    {
        d.initializer = deployer;
        d.curator = address(new CuratorAccount(signer, keeper, deployer));
        d.poolManager = _pm;
        d.aggregator = _feed;
        d.usdc = _usdc;
        d.weth = _weth;
        (d.currency0, d.currency1, d.oracleInverted) = orderTokens(_usdc, _weth);
        _deployVault(d);
        _firstDeposit(d, deployer, w);
        console.log("curator account", d.curator, "signer", signer);
        console.log("hook", d.hook);
    }

    function _beforePoolInit(Deployment memory d) internal override {
        IERC20(d.usdc).approve(d.hook, type(uint256).max);
        IERC20(d.weth).approve(d.hook, type(uint256).max);
    }

    function _firstDeposit(Deployment memory d, address to, uint256 w) private {
        (, int256 answer,,,) = AggregatorV3Interface(d.aggregator).latestRoundData();
        uint8 feedDecimals = AggregatorV3Interface(d.aggregator).decimals();
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 u = FullMath.mulDiv(w, uint256(answer) * 1e6, 10 ** (uint256(feedDecimals) + 18));
        (uint256 a0, uint256 a1) = d.usdc < d.weth ? (u, w) : (w, u);
        MandateHook(d.hook).depositInitial(a0, a1, to);
    }

    function _deploymentPath() internal view override returns (string memory) {
        return _path;
    }
}
