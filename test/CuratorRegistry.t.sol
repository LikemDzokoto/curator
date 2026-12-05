// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {CuratorRegistry, IUniversalResolver, IAgentRegistry} from "../script/curator/CuratorRegistry.sol";

/// TEST ONLY. Answers one name's addr and text records, and one agent's registration.
contract FakeEns {
    address public signer;
    mapping(string => string) public texts;
    string public uri;

    function set(address s, string calldata u) external {
        signer = s;
        uri = u;
    }

    function setText(string calldata k, string calldata v) external {
        texts[k] = v;
    }

    function tokenURI(uint256) external view returns (string memory) {
        return uri;
    }

    function resolve(bytes calldata, bytes calldata data) external view returns (bytes memory, address) {
        if (bytes4(data[:4]) == bytes4(keccak256("addr(bytes32)"))) return (abi.encode(signer), address(this));
        (, string memory key) = abi.decode(data[4:], (bytes32, string));
        return (abi.encode(texts[key]), address(this));
    }
}

contract CuratorRegistryTest is Test {
    string constant NAME = "alpha.curators.eth";
    bytes constant DNS = hex"05616c7068610863757261746f72730365746800";
    string constant LINK = "agent-registration[0xaa][7]";
    address constant SIGNER = address(0x51);
    address constant ACCOUNT = address(0xABcdEF);

    FakeEns ens;
    CuratorRegistry registry;
    bytes32 node;

    function setUp() public {
        vm.warp(1000);
        ens = new FakeEns();
        registry = new CuratorRegistry(IUniversalResolver(address(ens)), IAgentRegistry(address(ens)), "0xaa");
        node = registry.namehash(DNS);
        ens.set(SIGNER, 'data:application/json,{"endpoint":"alpha.curators.eth"}');
        ens.setText("curator.contract", Strings.toChecksumHexString(ACCOUNT));
        ens.setText(LINK, "1");
    }

    function _enroll() internal {
        registry.enroll(DNS, node, NAME, SIGNER, ACCOUNT, 7);
    }

    function test_namehashMatchesEns() public view {
        bytes32 eth = keccak256(abi.encodePacked(bytes32(0), keccak256("eth")));
        bytes32 parent = keccak256(abi.encodePacked(eth, keccak256("curators")));
        assertEq(node, keccak256(abi.encodePacked(parent, keccak256("alpha"))));
    }

    function test_AC_8_6_agreeingNameIsEnrolledAndRefreshed() public {
        _enroll();
        (address signer, address account, uint256 id,) = registry.curators(node);
        assertEq(signer, SIGNER);
        assertEq(account, ACCOUNT);
        assertEq(id, 7);
        vm.warp(2000);
        registry.refresh(DNS, NAME);
        (,,, uint64 checkedAt) = registry.curators(node);
        assertEq(checkedAt, 2000);
    }

    function test_AC_8_9_eachMismatchReverts() public {
        ens.set(address(0xBAD), ens.uri());
        vm.expectRevert(CuratorRegistry.SignerMismatch.selector);
        _enroll();
        ens.set(SIGNER, '{"endpoint":"other.eth"}');
        vm.expectRevert(CuratorRegistry.NoBackLink.selector);
        _enroll();
        ens.set(SIGNER, '{"endpoint":"alpha.curators.eth"}');
        ens.setText(LINK, "");
        vm.expectRevert(CuratorRegistry.LinkMissing.selector);
        _enroll();
        ens.setText("curator.contract", "");
        vm.expectRevert(CuratorRegistry.ContractMismatch.selector);
        _enroll();
        (address signer,,,) = registry.curators(node);
        assertEq(signer, address(0));
    }

    function test_AC_8_9_refreshOfAChangedNameRevertsAndKeepsTheOldCheckTime() public {
        _enroll();
        ens.setText(LINK, "");
        vm.warp(2000);
        vm.expectRevert(CuratorRegistry.LinkMissing.selector);
        registry.refresh(DNS, NAME);
        (,,, uint64 checkedAt) = registry.curators(node);
        assertEq(checkedAt, 1000);
    }
}
