// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Anvil-only token with configurable decimals and a public mint. Never imported by `src/`.
/// On testnet the pool pairs canonical WETH with our own mock USDC (ADR 0007, a later ticket).
contract MandateMockToken is ERC20 {
    uint8 private immutable _DECIMALS;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _DECIMALS = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _DECIMALS;
    }

    /// @notice Anyone can mint: this is a demo token on a local chain.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
