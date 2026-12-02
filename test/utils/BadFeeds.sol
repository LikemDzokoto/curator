// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice Test only. A feed (or curator) that reverts on every call.
contract RevertingContract {
    error Hostile();

    fallback() external payable {
        revert Hostile();
    }
}

/// @notice Test only. A feed that answers every call with 7 bytes of nonsense.
contract GarbageFeed {
    fallback() external payable {
        assembly {
            mstore(0, 0xdeadbeefdeadbeef)
            return(0, 7)
        }
    }
}
