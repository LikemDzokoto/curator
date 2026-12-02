// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Mandate} from "../../src/libraries/MandateTypes.sol";

/// @notice The default test mandate: the architecture's values (ARCHITECTURE.md, "The contract").
library MandateFixtures {
    address internal constant CURATOR = address(0xC0FFEE);
    address internal constant ORACLE = address(0xDA7A);
    address internal constant INITIALIZER = address(0x1217);

    /// @notice Constructor arguments for deployCodeTo: (manager, mandate, initializer).
    function constructorArgs(address manager, Mandate memory m, address initializer)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encode(manager, m, initializer);
    }

    function defaultMandate() internal pure returns (Mandate memory m) {
        m = Mandate({
            curator: CURATOR,
            tickSpacing: 60,
            floorBps: 2000,
            maxTickShift: 1200,
            minWidth: 600,
            maxWidth: 12000,
            maxMoveBpsPerEpoch: 5000,
            maxRebalancesPerEpoch: 4,
            minRebalanceInterval: 1 hours,
            epochLength: 1 days,
            curatorTimeout: 3 days,
            priceBandTicks: 150,
            oracle: ORACLE,
            oracleInverted: false,
            oracleMaxAge: 25 hours,
            perfFeeBps: 1000,
            receiptWindow: 1 hours
        });
    }
}
