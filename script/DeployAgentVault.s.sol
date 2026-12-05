// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {DeployTestnet} from "./DeployTestnet.s.sol";

/// @title DeployAgentVault
/// @notice A fresh Unichain Sepolia vault whose curator is the agent's address (CURATOR), deployed and first funded by a
/// different key (PRIVATE_KEY). Writes deployments/1301-agent.json and leaves deployments/1301.json alone.
contract DeployAgentVault is DeployTestnet {
    function _beforePoolInit(Deployment memory d) internal override {
        require(d.curator != d.initializer, "DeployAgentVault: set CURATOR to the agent address, not the deployer");
        super._beforePoolInit(d);
    }

    function _deploymentPath() internal pure override returns (string memory) {
        return "./deployments/1301-agent.json";
    }
}
