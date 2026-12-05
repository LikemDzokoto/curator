// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {EnsV2, IPermissionedResolver as R, IRegistryV2 as Reg} from "../script/EnsV2.s.sol";
import {CuratorRegistry} from "../script/curator/CuratorRegistry.sol";

interface IUniversalResolver {
    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory, address);
}

/// Runs the operator's registration steps against the real ENSv2 contracts on a Sepolia fork.
/// Opt in with ENS_RPC_URL=<an Ethereum Sepolia RPC>; skipped otherwise.
contract EnsV2ForkTest is Test, EnsV2 {
    bytes4 internal constant UNAUTHORIZED = bytes4(keccak256("EACUnauthorizedAccountRoles(uint256,uint256,address)"));
    bytes4 internal constant CANNOT_GRANT = bytes4(keccak256("EACCannotGrantRoles(uint256,uint256,address)"));
    bytes4 internal constant NOT_APPROVED = bytes4(keccak256("ERC1155MissingApprovalForAll(address,address)"));

    address internal owner = makeAddr("curator-ens-owner");
    address internal keeper = makeAddr("curator-ens-keeper");
    address internal alphaSigner = makeAddr("curator-ens-alpha");
    address internal ruleSigner = makeAddr("curator-ens-rule");
    string internal constant LABEL = "curators";

    bool internal forked;

    function setUp() public {
        string memory url = vm.envOr("ENS_RPC_URL", string(""));
        if (bytes(url).length == 0) return;
        vm.createSelectFork(url);
        forked = true;
    }

    modifier onFork() {
        if (!forked) {
            vm.skip(true);
            return;
        }
        // If the operator has already registered the real name, rehearse on an unused one.
        _;
    }

    /// If the operator has already registered the real name, rehearse on an unused one.
    function _label_() internal view returns (string memory) {
        return REGISTRAR.isAvailable(LABEL) ? LABEL : "curators-fork-rehearsal";
    }

    function _setUpNames() internal returns (string memory label, address resolver, uint256 a, uint256 b) {
        label = _label_();
        // The steps are internal, so the broadcaster is this contract's prank rather than a key.
        vm.startPrank(owner);
        _commit(owner, label);
        vm.warp(block.timestamp + 61);
        _register(owner, label, alphaSigner, ruleSigner, keeper);
        a = _identify("alpha", label);
        b = _identify("rule", label);
        resolver = resolverOf(owner, label);
        _link(resolver, dnsName("alpha", label), a, keeper);
        _link(resolver, dnsName("rule", label), b, keeper);
        vm.stopPrank();
    }

    function _identify(string memory sub, string memory label) internal returns (uint256) {
        (bool ok, bytes memory out) = IDENTITY.call(abi.encodeWithSignature("register(string)", agentURI(sub, label)));
        assertTrue(ok, "ERC-8004 register");
        return abi.decode(out, (uint256));
    }

    function _node(string memory sub, string memory label) internal pure returns (bytes32) {
        bytes32 eth = keccak256(abi.encodePacked(bytes32(0), keccak256("eth")));
        bytes32 parent = keccak256(abi.encodePacked(eth, keccak256(bytes(label))));
        return keccak256(abi.encodePacked(parent, keccak256(bytes(sub))));
    }

    function _text(string memory sub, string memory label, string memory key) internal view returns (string memory) {
        (bytes memory out,) = IUniversalResolver(UNIVERSAL_RESOLVER)
            .resolve(dnsName(sub, label), abi.encodeWithSignature("text(bytes32,string)", _node(sub, label), key));
        return abi.decode(out, (string));
    }

    function _addr(string memory sub, string memory label) internal view returns (address) {
        (bytes memory out,) = IUniversalResolver(UNIVERSAL_RESOLVER)
            .resolve(dnsName(sub, label), abi.encodeWithSignature("addr(bytes32)", _node(sub, label)));
        return abi.decode(out, (address));
    }

    /// Fork rehearsal only: AC-8.7 itself is manual and needs the operator's real transactions.
    function test_AC_8_7_forkRehearsal_namesRegisterResolveAndLinkBothWays() public onFork {
        (string memory label,, uint256 a, uint256 b) = _setUpNames();
        assertFalse(REGISTRAR.isAvailable(label));
        assertEq(_addr("alpha", label), alphaSigner);
        assertEq(_addr("rule", label), ruleSigner);
        assertEq(_text("alpha", label, linkKey(a)), "1");
        assertEq(_text("rule", label, linkKey(b)), "1");
    }

    function test_AC_9_2_keeperWritesScoreAndClearsLinksOnly() public onFork {
        (string memory label, address resolver, uint256 a,) = _setUpNames();
        bytes memory name = dnsName("alpha", label);

        vm.startPrank(keeper);
        R(resolver).setText(name, SCORE_KEY, "-12.5 over 3");
        R(resolver).setText(dnsName("rule", label), SCORE_KEY, "4 over 3");
        assertEq(_text("alpha", label, SCORE_KEY), "-12.5 over 3");
        R(resolver).setText(name, CONTRACT_KEY, "");
        R(resolver).setText(name, linkKey(a), "");
        assertEq(_text("alpha", label, linkKey(a)), "");
        vm.stopPrank();

        // Other text records, the address record and every other resolver write.
        bytes memory other = abi.encodeCall(R.setText, (name, "curator.endpoint", "x"));
        _denied(resolver, other, UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.setText, (name, linkKey(a + 1_000_000), "1")), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.setAddress, (name, 60, abi.encodePacked(keeper))), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.setName, (name, "x.eth")), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.setContenthash, (name, hex"01")), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.setData, (name, SCORE_KEY, hex"01")), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.linkToRecord, (name, 0)), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.upgradeToAndCall, (RESOLVER_IMPL, "")), UNAUTHORIZED);
        _denied(resolver, abi.encodeCall(R.grantSetterRoles, (other, keeper)), CANNOT_GRANT);
        bytes[] memory calls = new bytes[](1);
        calls[0] = other;
        _denied(resolver, abi.encodeCall(R.multicall, (calls)), UNAUTHORIZED);

        // The name's owner and resolver, for the parent (ETHRegistry) and a curator subname.
        _deniedRegistry(ETH_REGISTRY, label);
        _deniedRegistry(registryOf(owner, label), "alpha");
        _denied(
            registryOf(owner, label),
            abi.encodeCall(Reg.register, ("evil", keeper, address(0), resolver, 0, uint64(block.timestamp + 1 days))),
            UNAUTHORIZED
        );
        assertEq(_addr("alpha", label), alphaSigner);
    }

    function _deniedRegistry(address registry, string memory label) internal {
        uint256 id = Reg(registry).getTokenId(uint256(keccak256(bytes(label))));
        _denied(registry, abi.encodeCall(Reg.setResolver, (id, keeper)), UNAUTHORIZED);
        _denied(registry, abi.encodeCall(Reg.setSubregistry, (id, keeper)), UNAUTHORIZED);
        _denied(registry, abi.encodeCall(Reg.unregister, (id)), UNAUTHORIZED);
        _denied(registry, abi.encodeCall(Reg.safeTransferFrom, (owner, keeper, id, 1, "")), NOT_APPROVED);
        _denied(registry, abi.encodeCall(Reg.unsafeTransfer, (keeper, id, "")), NOT_APPROVED);
    }

    function _denied(address target, bytes memory data, bytes4 expected) internal {
        vm.prank(keeper);
        (bool ok, bytes memory out) = target.call(data);
        assertFalse(ok, "keeper write succeeded");
        assertEq(bytes4(out), expected, "unexpected revert reason");
    }

    function test_AC_8_6_forkRehearsal_registryEnrolsAgainstRealEns() public onFork {
        (string memory label,, uint256 a,) = _setUpNames();
        bytes memory dns = dnsName("alpha", label);
        address account = address(0xACC0);
        address resolver = resolverOf(owner, label);
        vm.prank(owner);
        R(resolver).setText(dns, CONTRACT_KEY, vm.toString(account));
        CuratorRegistry registry = this.newRegistry();
        registry.enroll(dns, registry.namehash(dns), string.concat("alpha.", label, ".eth"), alphaSigner, account, a);
    }
}
