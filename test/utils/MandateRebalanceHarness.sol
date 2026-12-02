// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Mandate, Rebalance} from "../../src/libraries/MandateTypes.sol";
import {MandateVaultHarness} from "./MandateVaultHarness.sol";

/// @notice TEST ONLY. The liquidity move of a rebalance arrives in ticket 13, so by default this stands in for it:
/// `_executeMove` does nothing and returns receipt id 0, which lets the public `executeRebalance` entry (intent and
/// every static bound, then the counters) be tested end to end. `useRealMove` switches to the shipped body, which
/// reverts. `setOpenReceipts` sets the open-receipt counter (receipts arrive in milestone 3). Never deployed outside tests.
contract MandateRebalanceHarness is MandateVaultHarness {
    bool public useRealMove;
    uint256 public moves;

    constructor(IPoolManager _poolManager, Mandate memory m, address _initializer)
        MandateVaultHarness(_poolManager, m, _initializer)
    {}

    function setOpenReceipts(uint16 n) external {
        openReceipts = n;
    }

    function setUseRealMove(bool v) external {
        useRealMove = v;
    }

    function _executeMove(Rebalance calldata r) internal override returns (uint256) {
        if (useRealMove) return super._executeMove(r);
        moves += 1;
        return 0;
    }
}
