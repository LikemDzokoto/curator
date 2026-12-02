// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {MandateHook} from "../../src/MandateHook.sol";
import {MandateLens, IMandateHook} from "../../src/MandateLens.sol";

/// @notice TEST ONLY. The views that moved off the hook to `MandateLens` (steering 21): a test reads `lensOf(vault).nav()`,
/// which deploys a throwaway lens for that hook, exactly what the frontend does with the deployed lens. Build the lens
/// BEFORE `vm.expectRevert` when the revert must come from the lens call itself.
function lensOf(MandateHook h) returns (MandateLens) {
    return new MandateLens(IMandateHook(address(h)));
}
