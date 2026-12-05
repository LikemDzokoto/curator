// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

interface IUniversalResolver {
    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory, address);
}

interface IAgentRegistry {
    function tokenURI(uint256 agentId) external view returns (string memory);
}

/// @title CuratorRegistry
/// @notice Lists curators whose ENS name agrees with itself, on Ethereum Sepolia: the name resolves to the signing key,
/// publishes the curator contract, carries the ENSIP-25 record for an ERC-8004 agent, and that agent's registration
/// names it back. Checked when enrolled and refreshed, never during a swap.
/// @dev The curator contract and its signer live on Unichain Sepolia, which this cannot read: it checks what the name
/// says, not that the vault agrees. The page compares the two.
contract CuratorRegistry {
    IUniversalResolver public immutable universalResolver;
    IAgentRegistry public immutable agents;
    /// ERC-7930 form of `agents`, as used in the ENSIP-25 text key.
    string public agentRegistry7930;

    struct Curator {
        address signer;
        address curatorContract;
        uint256 agentId;
        uint64 checkedAt;
    }

    mapping(bytes32 node => Curator) public curators;

    event Enrolled(bytes32 indexed node, string name, address signer, address curatorContract, uint256 agentId);

    error SignerMismatch();
    error ContractMismatch();
    error LinkMissing();
    error NoBackLink();
    error NotEnrolled();

    constructor(IUniversalResolver _resolver, IAgentRegistry _agents, string memory _agentRegistry7930) {
        universalResolver = _resolver;
        agents = _agents;
        agentRegistry7930 = _agentRegistry7930;
    }

    /// @notice Anyone may enrol: only what the name itself publishes passes.
    /// @param dnsName DNS wire format of `name`. @param node namehash of `name`.
    function enroll(
        bytes calldata dnsName,
        bytes32 node,
        string calldata name,
        address signer,
        address curatorContract,
        uint256 agentId
    ) public {
        require(node == namehash(dnsName), "node");
        require(namehash(_dns(name)) == node, "name");
        if (signer == address(0) || abi.decode(_read(dnsName, abi.encodeWithSignature("addr(bytes32)", node)), (address)) != signer) {
            revert SignerMismatch();
        }
        if (!Strings.equal(_text(dnsName, node, "curator.contract"), Strings.toChecksumHexString(curatorContract))) {
            revert ContractMismatch();
        }
        string memory key =
            string.concat("agent-registration[", agentRegistry7930, "][", Strings.toString(agentId), "]");
        if (bytes(_text(dnsName, node, key)).length == 0) revert LinkMissing();
        // The registration file names the ENS name as a quoted value.
        if (!_contains(bytes(agents.tokenURI(agentId)), bytes(string.concat('"', name, '"')))) revert NoBackLink();
        curators[node] = Curator(signer, curatorContract, agentId, uint64(block.timestamp));
        emit Enrolled(node, name, signer, curatorContract, agentId);
    }

    /// @notice Check an enrolled curator again. Reverts if the name no longer agrees; `checkedAt` then stays old.
    function refresh(bytes calldata dnsName, string calldata name) external {
        bytes32 node = namehash(dnsName);
        Curator memory c = curators[node];
        if (c.signer == address(0)) revert NotEnrolled();
        this.enroll(dnsName, node, name, c.signer, c.curatorContract, c.agentId);
    }

    function namehash(bytes memory dnsName) public pure returns (bytes32) {
        return _hashFrom(dnsName, 0);
    }

    function _hashFrom(bytes memory dns, uint256 at) private pure returns (bytes32) {
        uint256 length = uint8(dns[at]);
        if (length == 0) return bytes32(0);
        bytes memory label = new bytes(length);
        for (uint256 i; i < length; i++) {
            label[i] = dns[at + 1 + i];
        }
        return keccak256(abi.encodePacked(_hashFrom(dns, at + 1 + length), keccak256(label)));
    }

    /// DNS wire format of a dotted name.
    function _dns(string memory name) private pure returns (bytes memory out) {
        bytes memory s = bytes(name);
        bytes memory label;
        for (uint256 i; i <= s.length; i++) {
            if (i == s.length || s[i] == ".") {
                out = abi.encodePacked(out, uint8(label.length), label);
                label = "";
            } else {
                label = abi.encodePacked(label, s[i]);
            }
        }
        out = abi.encodePacked(out, uint8(0));
    }

    function _read(bytes calldata dnsName, bytes memory call) private view returns (bytes memory out) {
        (out,) = universalResolver.resolve(dnsName, call);
    }

    function _text(bytes calldata dnsName, bytes32 node, string memory key) private view returns (string memory) {
        return abi.decode(_read(dnsName, abi.encodeWithSignature("text(bytes32,string)", node, key)), (string));
    }

    function _contains(bytes memory hay, bytes memory needle) private pure returns (bool) {
        for (uint256 i; i + needle.length <= hay.length; i++) {
            uint256 j;
            while (j < needle.length && hay[i + j] == needle[j]) j++;
            if (j == needle.length) return true;
        }
        return false;
    }
}
