// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {CuratorRegistry, IUniversalResolver, IAgentRegistry} from "./curator/CuratorRegistry.sol";

// Interfaces written from the Sourcify-verified ENSv2 Sepolia sources (see docs/curator/ens.md).
struct Grant {
    address account;
    uint256 roleBitmap;
}

interface IMockToken {
    function mint(address to, uint256 amount) external;
    function approve(address spender, uint256 amount) external returns (bool);
}

interface IVerifiableFactory {
    function deployProxy(address implementation, uint256 salt, bytes calldata data) external returns (address);
}

interface IETHRegistrar {
    function isAvailable(string calldata label) external view returns (bool);
    function getRegisterPrice(string calldata label, uint64 duration, address token)
        external
        view
        returns (uint256 base, uint256 premium);
    function makeCommitment(string calldata, address, bytes32, address, address, uint64, bytes32)
        external
        pure
        returns (bytes32);
    function commit(bytes32 commitment) external;
    function register(string calldata, address, bytes32, address, address, uint64, address, bytes32)
        external
        returns (uint256);
}

/// Both ETHRegistry and each UserRegistry proxy.
interface IRegistryV2 {
    function initialize(Grant[] calldata grants) external;
    function setParent(address parent, string calldata label) external;
    function register(string calldata, address, address, address, uint256, uint64) external returns (uint256);
    function setResolver(uint256 anyId, address resolver) external;
    function setSubregistry(uint256 anyId, address registry) external;
    function unregister(uint256 anyId) external;
    function safeTransferFrom(address, address, uint256, uint256, bytes calldata) external;
    function unsafeTransfer(address to, uint256 tokenId, bytes calldata data) external;
    function getTokenId(uint256 anyId) external view returns (uint256);
}

interface IPermissionedResolver {
    function initialize(Grant[] calldata grants, bytes[] calldata calls) external;
    function setText(bytes calldata name, string calldata key, string calldata value) external;
    function setAddress(bytes calldata name, uint256 coinType, bytes calldata value) external;
    function setName(bytes calldata name, string calldata primaryName) external;
    function setContenthash(bytes calldata name, bytes calldata hash) external;
    function setData(bytes calldata name, string calldata key, bytes calldata value) external;
    function linkToRecord(bytes calldata name, uint256 recordId) external;
    function grantSetterRoles(bytes calldata setter, address account) external returns (bool);
    function upgradeToAndCall(address implementation, bytes calldata data) external;
    function multicall(bytes[] calldata data) external returns (bytes[] memory);
}

interface IIdentityRegistry {
    function register(string calldata agentURI) external returns (uint256 agentId);
}

/// Name setup on ENSv2 Sepolia. The OPERATOR runs each step with --broadcast; see docs/curator/ens.md.
///   commit()  -> wait 60 s -> register() -> identify() -> link(alphaId, ruleId)
/// Env: PRIVATE_KEY (name owner), ALPHA_SIGNER, RULE_SIGNER, KEEPER (addresses), ENS_LABEL (default curators).
contract EnsV2 is Script {
    IETHRegistrar public constant REGISTRAR = IETHRegistrar(0xf633e7FC17e2bbE0D0965D18ec1821dcB754a3d3);
    address public constant ETH_REGISTRY = 0xD4eBcbBdF463C9c45784603Db0dDD499BC44A8B4;
    IVerifiableFactory public constant FACTORY = IVerifiableFactory(0xDa70306C98E97eCe36F997a21368e53298572991);
    address public constant RESOLVER_IMPL = 0x115eb53F0c60696633855F90b138178Fb40b2b2C;
    address public constant REGISTRY_IMPL = 0x0822d199699f0a9D378617817a1439663234a126;
    address public constant PAY_TOKEN = 0x240b0316Df57887DBBE58b586508b19e633a14aa;
    address public constant UNIVERSAL_RESOLVER = 0xeEeEEEeE14D718C2B47D9923Deab1335E144EeEe;
    /// ERC-8004 IdentityRegistry on Ethereum Sepolia, and the same address in ERC-7930 form (ENSIP-25).
    address public constant IDENTITY = 0x8004A818BFB912233c491871b3d84c89A494BD9e;
    string public constant IDENTITY_7930 = "0x0001000003aa36a7148004a818bfb912233c491871b3d84c89a494bd9e";

    uint64 public constant DURATION = 365 days;
    /// Every role and admin role (one bit per nybble).
    uint256 public constant ALL_ROLES = type(uint256).max / 15;

    string public constant SCORE_KEY = "curator.score";
    string public constant CONTRACT_KEY = "curator.contract";
    string public constant LIMITS_KEY = "curator.limits";
    string public constant ENDPOINT_KEY = "curator.endpoint";
    /// The values of Deploy.defaultMandate, as published text. The vault's mandate() is what is enforced.
    string public constant LIMITS =
        '{"maxTickShift":1200,"minWidth":600,"maxWidth":12000,"maxMoveBpsPerEpoch":5000,"maxRebalancesPerEpoch":4,"minRebalanceInterval":3600,"epochLength":86400,"priceBandTicks":150}';

    function commit() external {
        require(block.chainid == 11155111, "Ethereum Sepolia only");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        _commit(vm.addr(pk), _label());
        vm.stopBroadcast();
    }

    function register() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address alpha = vm.envAddress("ALPHA_SIGNER");
        address rule = vm.envAddress("RULE_SIGNER");
        address keeper = vm.envAddress("KEEPER");
        vm.startBroadcast(pk);
        _register(vm.addr(pk), _label(), alpha, rule, keeper);
        vm.stopBroadcast();
    }

    /// One ERC-8004 entry per curator. Read the two agent ids from the mined `Registered` events, not the
    /// simulation: other users of the shared registry can take an id in between.
    function identify() external {
        string memory label = _label();
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        IIdentityRegistry(IDENTITY).register(agentURI("alpha", label));
        IIdentityRegistry(IDENTITY).register(agentURI("rule", label));
        vm.stopBroadcast();
    }

    function link(uint256 alphaId, uint256 ruleId) external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address keeper = vm.envAddress("KEEPER");
        string memory label = _label();
        vm.startBroadcast(pk);
        address resolver = resolverOf(vm.addr(pk), label);
        _link(resolver, dnsName("alpha", label), alphaId, keeper);
        _link(resolver, dnsName("rule", label), ruleId, keeper);
        vm.stopBroadcast();
    }

    /// Publish each curator's account (from the deployment files), the mandate limits and its page on the site (env
    /// PUBLIC_URL, the site's origin; each name gets PUBLIC_URL/agents/<sub>). Run after DeployCuratorVaults and register().
    function publish() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        string memory endpoint = vm.envString("PUBLIC_URL");
        string memory label = _label();
        address resolver = resolverOf(vm.addr(pk), label);
        string memory agent = vm.readFile("./deployments/1301-agent.json");
        string memory rule = vm.readFile("./deployments/1301-rule.json");
        vm.startBroadcast(pk);
        _publish(resolver, dnsName("alpha", label), vm.parseJsonAddress(agent, ".curator"), string.concat(endpoint, "/agents/alpha"));
        _publish(resolver, dnsName("rule", label), vm.parseJsonAddress(rule, ".curator"), string.concat(endpoint, "/agents/rule"));
        vm.stopBroadcast();
    }

    function _publish(address resolver, bytes memory name, address account, string memory endpoint) internal {
        IPermissionedResolver r = IPermissionedResolver(resolver);
        r.setText(name, CONTRACT_KEY, vm.toString(account));
        r.setText(name, LIMITS_KEY, LIMITS);
        r.setText(name, ENDPOINT_KEY, endpoint);
    }

    /// Deploy the curator registry and enrol both names. Run after publish(). ALPHA_ID and RULE_ID are the agent ids.
    function enroll() external {
        string memory label = _label();
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        CuratorRegistry registry = newRegistry();
        _enroll(registry, "alpha", label, vm.envAddress("ALPHA_SIGNER"), "./deployments/1301-agent.json", vm.envUint("ALPHA_ID"));
        _enroll(registry, "rule", label, vm.envAddress("RULE_SIGNER"), "./deployments/1301-rule.json", vm.envUint("RULE_ID"));
        vm.stopBroadcast();
        console.log("curator registry", address(registry));
    }

    function newRegistry() public returns (CuratorRegistry) {
        return new CuratorRegistry(IUniversalResolver(UNIVERSAL_RESOLVER), IAgentRegistry(IDENTITY), IDENTITY_7930);
    }

    function _enroll(
        CuratorRegistry registry,
        string memory sub,
        string memory label,
        address signer,
        string memory file,
        uint256 agentId
    ) internal {
        bytes memory dns = dnsName(sub, label);
        address account = vm.parseJsonAddress(vm.readFile(file), ".curator");
        registry.enroll(dns, registry.namehash(dns), string.concat(sub, ".", label, ".eth"), signer, account, agentId);
    }

    function _label() internal view returns (string memory) {
        return vm.envOr("ENS_LABEL", string("curators"));
    }

    // Proxy addresses are CREATE2 of (deployer, salt), so register() can recompute what commit() deployed.
    function _salt(string memory what, string memory label) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode("curator", what, label)));
    }

    function resolverOf(address owner, string memory label) public view returns (address) {
        return _predict(owner, _salt("resolver", label));
    }

    function registryOf(address owner, string memory label) public view returns (address) {
        return _predict(owner, _salt("registry", label));
    }

    function _predict(address owner, uint256 salt) internal view returns (address proxy) {
        (bool ok, bytes memory out) =
            address(FACTORY).staticcall(abi.encodeWithSignature("predictProxyAddress(address,uint256)", owner, salt));
        require(ok, "predict");
        proxy = abi.decode(out, (address));
    }

    function _secret(address owner, string memory label) internal pure returns (bytes32) {
        return keccak256(abi.encode("curator-commit", owner, label));
    }

    function _commit(address owner, string memory label) internal {
        require(REGISTRAR.isAvailable(label), "name taken: set ENS_LABEL=mandatecurators");
        Grant[] memory grants = new Grant[](1);
        grants[0] = Grant(owner, ALL_ROLES);
        address resolver = FACTORY.deployProxy(
            RESOLVER_IMPL,
            _salt("resolver", label),
            abi.encodeCall(IPermissionedResolver.initialize, (grants, new bytes[](0)))
        );
        address registry = FACTORY.deployProxy(
            REGISTRY_IMPL, _salt("registry", label), abi.encodeCall(IRegistryV2.initialize, (grants))
        );
        (uint256 base, uint256 premium) = REGISTRAR.getRegisterPrice(label, DURATION, PAY_TOKEN);
        IMockToken(PAY_TOKEN).mint(owner, base + premium);
        IMockToken(PAY_TOKEN).approve(address(REGISTRAR), base + premium);
        REGISTRAR.commit(REGISTRAR.makeCommitment(label, owner, _secret(owner, label), registry, resolver, DURATION, 0));
    }

    function _register(address owner, string memory label, address alphaSigner, address ruleSigner, address keeper)
        internal
    {
        address resolver = resolverOf(owner, label);
        address registry = registryOf(owner, label);
        REGISTRAR.register(label, owner, _secret(owner, label), registry, resolver, DURATION, PAY_TOKEN, 0);
        IRegistryV2(registry).setParent(ETH_REGISTRY, label);
        _subname(registry, resolver, owner, "alpha", dnsName("alpha", label), alphaSigner, keeper);
        _subname(registry, resolver, owner, "rule", dnsName("rule", label), ruleSigner, keeper);
        // Text roles are per key across every name in this resolver, so one grant per key covers both curators.
        _allow(resolver, SCORE_KEY, keeper);
        _allow(resolver, CONTRACT_KEY, keeper);
    }

    function _subname(
        address registry,
        address resolver,
        address owner,
        string memory sub,
        bytes memory name,
        address signer,
        address keeper
    ) internal {
        require(signer != keeper && signer != address(0), "bad signer");
        IRegistryV2(registry).register(sub, owner, address(0), resolver, 0, uint64(block.timestamp) + DURATION);
        IPermissionedResolver(resolver).setAddress(name, 60, abi.encodePacked(signer));
    }

    function _link(address resolver, bytes memory name, uint256 agentId, address keeper) internal {
        string memory key = linkKey(agentId);
        IPermissionedResolver(resolver).setText(name, key, "1");
        _allow(resolver, key, keeper);
    }

    function _allow(address resolver, string memory key, address keeper) internal {
        IPermissionedResolver(resolver)
            .grantSetterRoles(abi.encodeCall(IPermissionedResolver.setText, ("", key, "")), keeper);
    }

    function linkKey(uint256 agentId) public pure returns (string memory) {
        return string.concat("agent-registration[", IDENTITY_7930, "][", vm.toString(agentId), "]");
    }

    function agentURI(string memory sub, string memory label) public pure returns (string memory) {
        string memory name = string.concat(sub, ".", label, ".eth");
        return string.concat(
            'data:application/json,{"type":"https://eips.ethereum.org/EIPS/eip-8004#registration-v1","name":"',
            name,
            '","description":"Curator of a Uniswap v4 position (testnet)","services":[{"name":"ENS","endpoint":"',
            name,
            '","version":"v1"}],"active":true}'
        );
    }

    /// DNS wire format of <sub>.<label>.eth.
    function dnsName(string memory sub, string memory label) public pure returns (bytes memory) {
        return
            abi.encodePacked(
                uint8(bytes(sub).length), sub, uint8(bytes(label).length), label, uint8(3), "eth", uint8(0)
            );
    }
}
