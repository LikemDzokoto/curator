// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console} from "forge-std/Script.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Deploy} from "./Deploy.s.sol";
import {DemoRouter} from "./DemoRouter.sol";
import {CuratorAccount} from "./curator/CuratorAccount.sol";
import {MandateMockToken} from "./mocks/MandateMockToken.sol";
import {IWETH9} from "./DeployTestnet.s.sol";

/// @title DeployCuratorVaults
/// @notice Unichain Sepolia: one vault and pool per curator (the agent and the simple rule), each with its own
/// CuratorAccount, over the same mock USDC and canonical WETH. PRIVATE_KEY deploys, makes both first deposits and is
/// the operator who can revoke; it is not a curator signer. Writes deployments/1301-agent.json 1301-rule.json and 1301-router.json.
contract DeployCuratorVaults is Deploy {
    address internal constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address internal constant WETH = 0x4200000000000000000000000000000000000006;
    address internal constant ETH_USD_FEED = 0xd9c93081210dFc33326B2af4C2c11848095E6a9a;

    string private _path;

    function run() external override {
        require(block.chainid == 1301, "DeployCuratorVaults: Unichain Sepolia only");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        address agentSigner = vm.envAddress("ALPHA_SIGNER");
        address ruleSigner = vm.envAddress("RULE_SIGNER");
        address keeper = vm.envAddress("KEEPER");
        require(agentSigner != deployer && ruleSigner != deployer, "a curator signer must not be the deployer");
        require(agentSigner != ruleSigner, "the two curators need different signers");
        require(keeper != agentSigner && keeper != ruleSigner, "the keeper must not be a curator signer");
        // WETH in each vault's first deposit.
        uint256 w = vm.envOr("FIRST_DEPOSIT_WEI", uint256(0.001 ether));
        uint256 startBlock = block.number;

        vm.startBroadcast(pk);
        IWETH9(WETH).deposit{value: 2 * w}();
        MandateMockToken usdc = new MandateMockToken("Mock USDC", "mUSDC", 6);
        usdc.mint(deployer, 1_000_000e6);
        Deployment memory agent = _curatorVault(address(usdc), agentSigner, keeper, deployer, w);
        Deployment memory rule = _curatorVault(address(usdc), ruleSigner, keeper, deployer, w);
        // The router the synthetic swap driver trades through.
        address router = address(new DemoRouter(IPoolManager(POOL_MANAGER)));
        vm.stopBroadcast();

        _path = "./deployments/1301-agent.json";
        _write(agent, startBlock);
        _path = "./deployments/1301-rule.json";
        _write(rule, startBlock);
        vm.writeJson(vm.serializeAddress("router", "router", router), "./deployments/1301-router.json");
    }

    function _curatorVault(address usdc, address signer, address keeper, address deployer, uint256 w)
        private
        returns (Deployment memory d)
    {
        d.initializer = deployer;
        d.curator = address(new CuratorAccount(signer, keeper, deployer));
        d.poolManager = POOL_MANAGER;
        d.aggregator = ETH_USD_FEED;
        d.usdc = usdc;
        d.weth = WETH;
        (d.currency0, d.currency1, d.oracleInverted) = orderTokens(usdc, WETH);
        _deployVault(d);
        _firstDeposit(d, deployer, w);
        console.log("curator account", d.curator, "signer", signer);
        console.log("hook", d.hook);
    }

    /// @dev Approvals go in before `initialize`, so nothing sits between it and the first deposit.
    function _beforePoolInit(Deployment memory d) internal override {
        IERC20(d.usdc).approve(d.hook, type(uint256).max);
        IERC20(d.weth).approve(d.hook, type(uint256).max);
    }

    /// @dev `w` of WETH and the mock USDC it is worth at the feed's price.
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
