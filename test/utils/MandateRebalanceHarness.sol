// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Mandate} from "../../src/libraries/MandateTypes.sol";
import {MandateVaultHarness} from "./MandateVaultHarness.sol";

/// @notice TEST ONLY. The real hook (real `executeRebalance` and move) plus the vault harness's `fundIdle` and
/// `addToSlot`, and `setOpenReceipts`, which sets the open-receipt counter (receipts arrive in milestone 3).
/// Never deployed outside tests.
contract MandateRebalanceHarness is MandateVaultHarness {
    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer)
        MandateVaultHarness(_poolManager, m, _initializer)
    {}

    function setOpenReceipts(uint16 n) external {
        openReceipts = n;
    }
}
