// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {MandateHook} from "../src/MandateHook.sol";
import {MandateLens, IMandateHook} from "../src/MandateLens.sol";
import {Mandate} from "../src/libraries/MandateTypes.sol";
import {PriceGuard} from "../src/libraries/PriceGuard.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";
import {MockV3Aggregator} from "../test/utils/MockV3Aggregator.sol";
import {MandateMockToken} from "./mocks/MandateMockToken.sol";

/// @title Deploy
/// @notice Anvil deployment (chain 31337): PoolManager, a 6-decimals mock USDC, an 18-decimals mock WETH, a mock
/// Chainlink aggregator (anvil only: testnet uses the real feed), the MandateHook at a mined
/// address through the CREATE2 deployer, and the one pool, initialized at the oracle tick.
contract Deploy is Script {
    using PoolIdLibrary for PoolKey;

    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    /// beforeInitialize | beforeAddLiquidity | beforeSwap | beforeDonate = 0x28A0.
    uint160 internal constant FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG
    );
    /// Anvil account 1: the default curator when CURATOR is not set.
    address internal constant DEFAULT_CURATOR = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;
    /// The mock feed quotes USD per ETH with 8 decimals, like Chainlink's ETH/USD.
    uint8 internal constant FEED_DECIMALS = 8;
    int256 internal constant MOCK_ETH_USD = 2500e8;
    uint24 internal constant POOL_FEE = 3000;
    int24 internal constant TICK_SPACING = 60;

    struct Deployment {
        address poolManager;
        address hook;
        address lens;
        address usdc;
        address weth;
        address aggregator;
        address curator;
        address initializer;
        Currency currency0;
        Currency currency1;
        bool oracleInverted;
        bytes32 salt;
        PoolId poolId;
        int24 poolTick;
        int24 oracleTick;
    }

    function run() external virtual {
        require(block.chainid == 31337, "Deploy: anvil only (chain 31337)");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address broadcaster = vm.addr(pk);
        address curator = vm.envOr("CURATOR", DEFAULT_CURATOR);
        // The first block the contracts can appear in: scan logs from here.
        uint256 startBlock = block.number;

        vm.startBroadcast(pk);
        MandateMockToken usdc = new MandateMockToken("Mock USDC", "mUSDC", 6);
        MandateMockToken weth = new MandateMockToken("Mock WETH", "mWETH", 18);
        usdc.mint(broadcaster, 10_000_000e6);
        weth.mint(broadcaster, 10_000e18);
        Deployment memory d = deployAll(broadcaster, curator, address(usdc), address(weth));
        vm.stopBroadcast();

        _write(d, startBlock);
    }

    /// @notice Everything after the tokens exist. `initializer` must be the account that sends these calls
    /// (the broadcaster in `run`, a prank in tests): it owns the PoolManager, is named in the hook and
    /// initializes the pool.
    function deployAll(address initializer, address curator, address usdc, address weth)
        public
        returns (Deployment memory d)
    {
        d.initializer = initializer;
        d.curator = curator;
        d.usdc = usdc;
        d.weth = weth;
        (d.currency0, d.currency1, d.oracleInverted) = orderTokens(usdc, weth);

        d.poolManager = address(new PoolManager(initializer));
        d.aggregator = address(new MockV3Aggregator(FEED_DECIMALS, MOCK_ETH_USD));
        _deployVault(d);
    }

    /// @dev Mines and deploys the hook and the lens against `d.poolManager` and `d.aggregator` (both already set, with
    /// the tokens, curator and initializer), and initializes the pool at the feed's tick.
    function _deployVault(Deployment memory d) internal {
        address initializer = d.initializer;
        Mandate memory m = defaultMandate(d.curator, d.aggregator, d.oracleInverted);
        bytes memory args = abi.encode(IPoolManager(d.poolManager), m, initializer);
        address mined;
        (mined, d.salt) = HookMiner.find(CREATE2_DEPLOYER, FLAGS, type(MandateHook).creationCode, args);

        // The CREATE2 deployer proxy takes salt (32 bytes) then the init code.
        (bool ok,) = CREATE2_DEPLOYER.call(abi.encodePacked(d.salt, type(MandateHook).creationCode, args));
        require(ok, "Deploy: CREATE2 deployer call failed");
        d.hook = mined;
        require(mined.code.length != 0, "Deploy: no code at the mined address");
        require(address(MandateHook(mined).poolManager()) == d.poolManager, "Deploy: hook is not the mined one");
        require(uint160(mined) & Hooks.ALL_HOOK_MASK == FLAGS, "Deploy: wrong permission bits");

        // Price the pool at the oracle with the same library the hook uses, reading the feed. The hook's own
        // oracleTick() needs the pool's token decimals, so it only works once the pool is bound.
        PoolKey memory key = PoolKey({
            currency0: d.currency0,
            currency1: d.currency1,
            fee: POOL_FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(mined)
        });
        (, int256 answer,,,) = AggregatorV3Interface(d.aggregator).latestRoundData();
        require(answer > 0, "Deploy: bad feed answer");
        int24 startTick = PriceGuard.tickFromAnswer(
            uint256(answer),
            AggregatorV3Interface(d.aggregator).decimals(),
            IERC20Metadata(Currency.unwrap(d.currency0)).decimals(),
            IERC20Metadata(Currency.unwrap(d.currency1)).decimals(),
            d.oracleInverted
        );
        // The read-only views live in the stateless lens, which the frontend reads from deployments/<chainId>.json.
        // It only stores the hook's address, so it goes in before `initialize`: the demo's first deposit follows that at once.
        d.lens = address(new MandateLens(IMandateHook(mined)));
        _beforePoolInit(d);
        IPoolManager(d.poolManager).initialize(key, TickMath.getSqrtPriceAtTick(startTick));

        d.poolId = key.toId();
        (, d.poolTick,,) = StateLibrary.getSlot0(IPoolManager(d.poolManager), d.poolId);
        // Now bound: read the lens's oracle view and compare.
        d.oracleTick = MandateLens(d.lens).oracleTick();
        int256 diff = int256(d.poolTick) - int256(d.oracleTick);
        uint256 dist = uint256(diff < 0 ? -diff : diff);
        console.log("oracleInverted:", d.oracleInverted);
        console.log("pool tick:", vm.toString(int256(d.poolTick)));
        console.log("oracle tick (lens view):", vm.toString(int256(d.oracleTick)));
        console.log("difference (ticks):", dist);
        require(dist <= m.priceBandTicks, "Deploy: pool is not at the oracle tick");
        require(MandateHook(mined).bound(), "Deploy: hook did not bind");
    }

    /// @dev Runs in the broadcast just before the pool is initialized (`d.hook` and `d.lens` exist). Demo.s.sol approves
    /// its first deposit here.
    function _beforePoolInit(Deployment memory d) internal virtual {}

    /// @notice Token order is by address. The feed quotes USD per ETH, i.e. USDC per WETH, so it matches the
    /// library's non-inverted convention (token1 per token0) exactly when WETH is currency0. When USDC sorts
    /// first the feed quotes token0 per token1, so the mandate is inverted. The price guard then swaps the
    /// token decimals before negating the tick; that is its job, not this script's.
    function orderTokens(address usdc, address weth) public pure returns (Currency c0, Currency c1, bool inverted) {
        if (usdc < weth) return (Currency.wrap(usdc), Currency.wrap(weth), true);
        return (Currency.wrap(weth), Currency.wrap(usdc), false);
    }

    /// @notice The default mandate (ARCHITECTURE.md, "The contract").
    function defaultMandate(address curator, address oracle, bool oracleInverted)
        public
        pure
        returns (Mandate memory m)
    {
        m = Mandate({
            curator: curator,
            tickSpacing: TICK_SPACING,
            floorBps: 2000,
            maxTickShift: 1200,
            minWidth: 600,
            maxWidth: 12000,
            maxMoveBpsPerEpoch: 5000,
            maxRebalancesPerEpoch: 4,
            minRebalanceInterval: 1 hours,
            epochLength: 1 days,
            curatorTimeout: 3 days,
            priceBandTicks: 150,
            oracle: oracle,
            oracleInverted: oracleInverted,
            oracleMaxAge: 25 hours,
            // Curator pay is disabled: the fee budget can be bypassed by recycling fees (ADR 0011).
            perfFeeBps: 0,
            receiptWindow: 1 hours
        });
    }

    function _deploymentPath() internal view virtual returns (string memory) {
        return string.concat("./deployments/", vm.toString(block.chainid), ".json");
    }

    function _write(Deployment memory d, uint256 startBlock) internal {
        string memory k = "deployment";
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "hook", d.hook);
        vm.serializeAddress(k, "lens", d.lens);
        vm.serializeAddress(k, "poolManager", d.poolManager);
        vm.serializeAddress(k, "usdc", d.usdc);
        vm.serializeAddress(k, "weth", d.weth);
        vm.serializeAddress(k, "currency0", Currency.unwrap(d.currency0));
        vm.serializeAddress(k, "currency1", Currency.unwrap(d.currency1));
        vm.serializeAddress(k, "aggregator", d.aggregator);
        vm.serializeBool(k, "oracleInverted", d.oracleInverted);
        // Written for anvil only. Public deployment files are committed and leave it out: readers derive it from
        // the hook's poolKey().
        if (block.chainid == 31337) vm.serializeBytes32(k, "poolId", PoolId.unwrap(d.poolId));
        vm.serializeAddress(k, "curator", d.curator);
        vm.serializeAddress(k, "initializer", d.initializer);
        string memory json = vm.serializeUint(k, "deploymentBlock", startBlock);
        string memory path = _deploymentPath();
        vm.writeJson(json, path);
        console.log("wrote", path);
    }
}
