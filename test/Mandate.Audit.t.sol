// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {Deploy} from "../script/Deploy.s.sol";

/// AC-8.5: the repo-level audit that `forge test` can check itself.
/// The one use of MockV3Aggregator outside test/ is script/Deploy.s.sol (anvil only), see docs/test-counts.md.
contract MandateAuditTest is Test {
    function test_audit_AC85_noSourceUnderSrcNamesTheMockAggregator() public view {
        VmSafe.DirEntry[] memory entries = vm.readDir("src", 4);
        uint256 files;
        for (uint256 i; i < entries.length; i++) {
            if (entries[i].isDir) continue;
            files++;
            string memory body = vm.readFile(entries[i].path);
            assertEq(vm.indexOf(body, "MockV3Aggregator"), type(uint256).max, entries[i].path);
        }
        assertGt(files, 5, "AC-8.5: src/ was actually scanned");
    }

    function test_audit_AC85_theDeployScriptWithTheMockAggregatorRefusesAnyChainButAnvil() public {
        Deploy script = new Deploy();
        vm.chainId(1301);
        vm.expectRevert("Deploy: anvil only (chain 31337)");
        script.run();
    }

    function test_audit_AC85_theGasTableIsCommitted() public view {
        string memory table = vm.readFile("docs/gas.txt");
        string[5] memory rows = ["| deposit ", "| withdraw ", "| executeRebalance ", "| settleReceipt ", "| swap "];
        for (uint256 i; i < rows.length; i++) {
            assertTrue(vm.indexOf(table, rows[i]) != type(uint256).max, rows[i]);
        }
    }
}
