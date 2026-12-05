// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/// @title CuratorAccount
/// @notice The address written into a vault's mandate as curator. It accepts (ERC-1271) what `signer` signed until the
/// keeper or the operator revokes it. Revocation is permanent. It holds no funds and can call nothing, so revoking only
/// stops new rebalance intents: deposits, withdrawals and open receipts are untouched.
/// @dev The keeper is trusted: the chain does not check why it revoked.
contract CuratorAccount {
    bytes4 private constant MAGIC = 0x1626ba7e;
    bytes4 private constant INVALID = 0xffffffff;

    address public immutable signer;
    address public immutable keeper;
    address public immutable operator;
    bool public revoked;

    event Revoked(address indexed by, string reason);

    error NotAllowed();
    error AlreadyRevoked();
    error ZeroAddress();

    constructor(address _signer, address _keeper, address _operator) {
        if (_signer == address(0) || _keeper == address(0) || _operator == address(0)) revert ZeroAddress();
        signer = _signer;
        keeper = _keeper;
        operator = _operator;
    }

    function revoke(string calldata reason) external {
        if (msg.sender != keeper && msg.sender != operator) revert NotAllowed();
        if (revoked) revert AlreadyRevoked();
        revoked = true;
        emit Revoked(msg.sender, reason);
    }

    function isValidSignature(bytes32 hash, bytes calldata sig) external view returns (bytes4) {
        if (revoked) return INVALID;
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(hash, sig);
        return err == ECDSA.RecoverError.NoError && recovered == signer ? MAGIC : INVALID;
    }
}
