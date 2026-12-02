// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {MandateHook} from "../../src/MandateHook.sol";
import {Mandate, Rebalance} from "../../src/libraries/MandateTypes.sol";

/// @notice TEST ONLY. `_verifyIntent` is internal until executeRebalance (tickets 12 and 13) calls it; this exposes it
/// so the signature, nonce and deadline checks can be tested on their own. Never deployed outside tests.
contract MandateIntentHarness is MandateHook {
    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer)
        MandateHook(_poolManager, m, _initializer)
    {}

    function verifyIntent(Rebalance calldata r, bytes calldata sig) external returns (bytes32) {
        return _verifyIntent(r, sig);
    }
}
