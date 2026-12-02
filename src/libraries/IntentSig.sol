// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {SignatureChecker} from "@openzeppelin/contracts/utils/cryptography/SignatureChecker.sol";

/// @title IntentSig
/// @notice Signature check for the curator's Rebalance intents. `public`, so the hook reaches it with DELEGATECALL
/// and the ECDSA and ERC-1271 code lives in the linked library, not in the hook's 24,576 byte limit.
library IntentSig {
    /// @notice Whether `sig` is `signer`'s signature over `digest`. An externally owned `signer` is checked with
    /// ECDSA (OpenZeppelin's `tryRecover` rejects a malleable high-`s` signature, a bad length and a zero recovery);
    /// a contract `signer` is asked through ERC-1271, so a Safe can be the curator. Never reverts for a bad signature.
    function isValid(address signer, bytes32 digest, bytes calldata sig) public view returns (bool) {
        return SignatureChecker.isValidSignatureNowCalldata(signer, digest, sig);
    }
}
