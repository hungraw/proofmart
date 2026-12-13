// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {PoidhV2Reissue} from "../src/PoidhV2Reissue.sol";
import {DeployReissue} from "../script/DeployReissue.s.sol";

contract PoidhV2ReissueTest is Test {
    DeployReissue deploy = new DeployReissue();
    PoidhV2Reissue reissue;
    // poidh's Base Safe, the royalty receiver of the old v2 collection
    address constant SAFE = 0xdA0fc970CBa6f541ba39276A46E1118aCeBa3916;

    function setUp() public {
        (address original, address receiver, PoidhV2Reissue.Copy[][] memory batches) = deploy.load("base");
        reissue = new PoidhV2Reissue(original, "base", receiver, deploy.hashes(batches));
    }

    function batches() internal view returns (PoidhV2Reissue.Copy[][] memory b) {
        (,, b) = deploy.load("base");
    }

    function test_mintsTheWholeListThenCloses() public {
        PoidhV2Reissue.Copy[][] memory batches = batches();
        uint256 n;
        for (uint256 b; b < batches.length; ++b) {
            reissue.mint(batches[b]);
            for (uint256 i; i < batches[b].length; ++i) {
                assertEq(reissue.ownerOf(batches[b][i].id), batches[b][i].to);
                ++n;
            }
        }
        assertEq(n, 532);
        (address to, uint256 amount) = reissue.royaltyInfo(batches[0][0].id, 1 ether);
        assertEq(to, SAFE);
        assertEq(amount, 0.05 ether);
        vm.expectRevert();
        reissue.mint(batches[0]);
    }

    function test_rejectsAChangedRecipient() public {
        PoidhV2Reissue.Copy[][] memory batches = batches();
        batches[0][0].to = address(0xBAD);
        vm.expectRevert(PoidhV2Reissue.WrongBatch.selector);
        reissue.mint(batches[0]);
    }

    function test_rejectsBatchesOutOfOrder() public {
        PoidhV2Reissue.Copy[] memory second = batches()[1];
        vm.expectRevert(PoidhV2Reissue.WrongBatch.selector);
        reissue.mint(second);
    }
}
