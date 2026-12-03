// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";

/// @notice The README is graded material: these checks keep its required statements in place.
contract ReadmeTest is Test {
    function _has(string memory text, string memory needle, string memory why) internal pure {
        assertTrue(vm.contains(text, needle), string.concat(why, ": missing ", needle));
    }

    function test_AC91_AC92_theReadmeCoversGate1AndOnePartnerLine() public view {
        string memory r = vm.readFile("./README.md");
        string memory id = "AC-9.1";
        _has(r, "### Hook permissions", id);
        _has(r, "Nothing beyond their own transactions", id);
        _has(r, "EIP-712 `Rebalance` intents", id);
        _has(r, "Executor (anyone)", id);
        _has(r, "## Parameters", id);
        _has(r, "docs/threat-model.md", id);
        _has(r, "docs/test-counts.md", id);
        _has(r, "CuratedLP", id);
        _has(r, "git -c core.longpaths=true clone --recurse-submodules", id);
        id = "AC-9.2";
        _has(r, "No partner integrations.", id);
        _has(r, "0xd9c93081210dFc33326B2af4C2c11848095E6a9a", id);
        _has(r, "src/libraries/PriceGuard.sol", id);
        assertEq(vm.split(r, "No partner integrations.").length, 2, "AC-9.2: exactly one partner line");
    }

    function test_AC121_AC122_thePageSpecificationCoversSixPagesAndSaysTheyAreNotBuilt() public view {
        string memory r = vm.readFile("./docs/pages.md");
        string memory id = "AC-12.1";
        _has(vm.readFile("./README.md"), "docs/pages.md", id);
        _has(r, "# Pages to build", id);
        _has(r, "### 1. Pool Overview", id);
        _has(r, "### 2. Mandate, with the curator console", id);
        _has(r, "### 3. Decision Receipts", id);
        _has(r, "### 4. Refused Moves", id);
        _has(r, "### 5. Exit", id);
        _has(r, "### 6. Replay", id);
        id = "AC-12.2";
        _has(r, "not built or deployed by this submission's agents", id);
        _has(r, "Curator pay is disabled on this deployment", id);
        _has(r, "Do not claim receipts catch churn", id);
    }
}
