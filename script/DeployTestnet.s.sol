// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console} from "forge-std/Script.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";
import {Deploy} from "./Deploy.s.sol";
import {MandateMockToken} from "./mocks/MandateMockToken.sol";

interface IWETH9 {
    function deposit() external payable;
}

/// @title DeployTestnet
/// @notice Unichain Sepolia (chain 1301): our own mock USDC, canonical WETH, the chain's PoolManager and the real
/// Chainlink ETH/USD proxy. In one broadcast: wrap ETH, deploy the token, the hook (mined, with its linked libraries)
/// and the lens, initialize the pool at the feed's tick, and make the first deposit in the transaction right after.
/// The deployer is the initializer and, unless CURATOR is set, the curator. Writes deployments/1301.json.
contract DeployTestnet is Deploy {
    uint256 internal constant CHAIN_ID = 1301;
    /// From developers.uniswap.org, v4 deployments, Unichain Sepolia.
    address internal constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    /// OP-stack canonical WETH.
    address internal constant WETH = 0x4200000000000000000000000000000000000006;
    /// Chainlink ETH/USD proxy (ADR 0004); its description is checked below.
    address internal constant ETH_USD_FEED = 0xd9c93081210dFc33326B2af4C2c11848095E6a9a;
    uint256 internal constant WRAP = 0.05 ether;
    uint256 internal constant FIRST_DEPOSIT_WETH = 0.02 ether;
    uint256 internal constant MOCK_USDC_SUPPLY = 1_000_000e6;

    uint256 private _pk;

    function run() external override {
        require(block.chainid == CHAIN_ID, "DeployTestnet: Unichain Sepolia only (chain 1301)");
        _pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(_pk);
        uint256 startBlock = block.number;
        _checkExternal();

        Deployment memory d;
        d.initializer = deployer;
        d.curator = vm.envOr("CURATOR", deployer);
        d.poolManager = POOL_MANAGER;
        d.aggregator = ETH_USD_FEED;
        d.weth = WETH;

        vm.startBroadcast(_pk);
        IWETH9(WETH).deposit{value: vm.envOr("WRAP_WEI", _defaultWrap())}();
        MandateMockToken usdc = new MandateMockToken("Mock USDC", "mUSDC", 6);
        usdc.mint(deployer, MOCK_USDC_SUPPLY);
        d.usdc = address(usdc);
        (d.currency0, d.currency1, d.oracleInverted) = orderTokens(d.usdc, WETH);
        _deployVault(d);
        _firstDeposit(d, deployer);
        vm.stopBroadcast();

        _write(d, startBlock);
        console.log("hook", d.hook);
        console.log("lens", d.lens);
        console.log("mock USDC", d.usdc);
        console.log("perfFeeBps", MandateHook(d.hook).mandate().perfFeeBps);
    }

    /// @dev ETH wrapped when WRAP_WEI is unset.
    function _defaultWrap() internal pure virtual returns (uint256) {
        return WRAP;
    }

    /// @dev WETH in the first deposit when FIRST_DEPOSIT_WEI is unset.
    function _defaultFirstDeposit() internal pure virtual returns (uint256) {
        return FIRST_DEPOSIT_WETH;
    }

    /// @dev Approvals go in before `initialize`, so nothing sits between it and the first deposit.
    function _beforePoolInit(Deployment memory d) internal virtual override {
        IERC20(d.usdc).approve(d.hook, type(uint256).max);
        IERC20(d.weth).approve(d.hook, type(uint256).max);
    }

    /// @dev FIRST_DEPOSIT_WEI of WETH (default `_defaultFirstDeposit`) and the mock USDC it is worth at the feed's price.
    function _firstDeposit(Deployment memory d, address to) private {
        (, int256 answer,,,) = AggregatorV3Interface(d.aggregator).latestRoundData();
        uint8 feedDecimals = AggregatorV3Interface(d.aggregator).decimals();
        uint256 w = vm.envOr("FIRST_DEPOSIT_WEI", _defaultFirstDeposit());
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 u = FullMath.mulDiv(w, uint256(answer) * 1e6, 10 ** (uint256(feedDecimals) + 18));
        (uint256 a0, uint256 a1) = d.usdc < d.weth ? (u, w) : (w, u);
        uint256 shares = MandateHook(d.hook).depositInitial(a0, a1, to);
        console.log("first deposit WETH / mock USDC (raw units)", w, u);
        console.log("shares minted", shares);
    }

    function _checkExternal() private view {
        require(POOL_MANAGER.code.length != 0, "DeployTestnet: no code at PoolManager");
        require(WETH.code.length != 0, "DeployTestnet: no code at WETH");
        AggregatorV3Interface feed = AggregatorV3Interface(ETH_USD_FEED);
        (bool ok, bytes memory ret) = ETH_USD_FEED.staticcall(abi.encodeWithSignature("description()"));
        require(ok, "DeployTestnet: feed has no description");
        string memory description = abi.decode(ret, (string));
        require(keccak256(bytes(description)) == keccak256("ETH / USD"), "DeployTestnet: not the ETH/USD feed");
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        require(answer > 0 && block.timestamp < updatedAt + 25 hours, "DeployTestnet: feed answer bad or stale");
        console.log("PoolManager code size", POOL_MANAGER.code.length);
        console.log("feed", description);
        console.log("feed decimals", feed.decimals());
        console.log("feed answer / updatedAt", uint256(answer), updatedAt);
    }
}
