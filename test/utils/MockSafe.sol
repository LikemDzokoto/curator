// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/// @notice TEST ONLY. A one-owner ERC-1271 wallet shaped like a Safe: it accepts a hash if its owner signed it.
/// `mode` 1 answers with a wrong magic value, 2 reverts.
contract MockSafe {
    bytes4 internal constant MAGIC = 0x1626ba7e;
    address public immutable owner;
    uint8 public mode;

    constructor(address _owner) {
        owner = _owner;
    }

    function setMode(uint8 m) external {
        mode = m;
    }

    function isValidSignature(bytes32 hash, bytes calldata sig) external view returns (bytes4) {
        if (mode == 2) revert("MockSafe: reverts");
        if (mode == 1) return 0xffffffff;
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(hash, sig);
        return err == ECDSA.RecoverError.NoError && recovered == owner ? MAGIC : bytes4(0xffffffff);
    }
}
