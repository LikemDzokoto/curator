// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title TokenOps
/// @notice Moving the pool tokens in and out of the hook. `public`, so the hook reaches it with DELEGATECALL: the
/// token sees the hook as the caller, while SafeERC20's code lives in the linked library, not the hook's size limit.
library TokenOps {
    using SafeERC20 for IERC20;

    /// @notice The token delivered less than the amount asked (fee-on-transfer tokens are unsupported).
    error TransferShortfall(address token, uint256 expected, uint256 received);

    /// @notice Pull exactly `amount` of `token` from `from` into the hook. A token that delivers anything else
    /// (fee on transfer) is refused, because idle must equal the hook's balance.
    function pull(address token, address from, uint256 amount) public {
        if (amount == 0) return;
        uint256 before = IERC20(token).balanceOf(address(this));
        // `from` is always the external caller (msg.sender of deposit or depositInitial), never an arbitrary account.
        // forge-lint: disable-next-line(arbitrary-send-erc20)
        IERC20(token).safeTransferFrom(from, address(this), amount);
        uint256 got = IERC20(token).balanceOf(address(this)) - before;
        if (got != amount) revert TransferShortfall(token, amount, got);
    }

    /// @notice Send `amount` of `token` from the hook to `to` (reverts if the token refuses).
    function push(address token, address to, uint256 amount) public {
        if (amount > 0) IERC20(token).safeTransfer(to, amount);
    }

    /// @notice `amount` of `token` rescaled to 18 decimals (shares have 18 decimals).
    function scaleTo18(address token, uint256 amount) public view returns (uint256) {
        uint8 d = IERC20Metadata(token).decimals();
        return d <= 18 ? amount * 10 ** (18 - d) : amount / 10 ** (d - 18);
    }
}
