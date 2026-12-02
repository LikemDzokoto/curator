// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {AggregatorV3Interface} from "../../src/interfaces/AggregatorV3Interface.sol";

/// @notice Test-only stand-in for a Chainlink aggregator (unit and fuzz tests only: never scripts or src).
/// Same shape as Chainlink's MockV3Aggregator, written fresh for this repo.
contract MockV3Aggregator is AggregatorV3Interface {
    uint8 public immutable override decimals;
    uint80 public latestRound;
    int256 internal _answer;
    uint256 internal _updatedAt;

    constructor(uint8 _decimals, int256 initialAnswer) {
        decimals = _decimals;
        updateAnswer(initialAnswer);
    }

    /// @notice A new round answered now.
    function updateAnswer(int256 answer) public {
        updateRoundData(answer, block.timestamp);
    }

    /// @notice A new round answered at a chosen time (to test staleness and incomplete rounds).
    function updateRoundData(int256 answer, uint256 updatedAt) public {
        latestRound++;
        _answer = answer;
        _updatedAt = updatedAt;
    }

    function latestRoundData() external view override returns (uint80, int256, uint256, uint256, uint80) {
        return (latestRound, _answer, _updatedAt, _updatedAt, latestRound);
    }
}
