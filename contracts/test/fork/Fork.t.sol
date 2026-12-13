// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {PoidhMarket} from "../../src/PoidhMarket.sol";
import {PoidhV2Reissue} from "../../src/PoidhV2Reissue.sol";
import {DeployReissue} from "../../script/DeployReissue.s.sol";

interface INFT {
    function ownerOf(uint256 id) external view returns (address);
    function approve(address to, uint256 id) external;
}

/// List, cancel, buy and withdraw on the real collections. Run with: FOUNDRY_PROFILE=fork forge test
contract Fork is Test {
    PoidhMarket market;
    address buyer = makeAddr("buyer");

    function test_arbitrum() public {
        vm.createSelectFork("https://arbitrum.gateway.tenderly.co");
        uint256 reissued = deployReissue("arbitrum");
        market = new PoidhMarket();
        (address v1, address v2, address v3) = market.collections();
        roundTrip(v1, 1, 0.05 ether); // v1 pays 5% to poidh's Arbitrum Safe
        roundTrip(v2, reissued, 0.05 ether);
        roundTrip(v3, 1, 0);
    }

    function test_base() public {
        vm.createSelectFork("https://mainnet.base.org");
        uint256 reissued = deployReissue("base");
        market = new PoidhMarket();
        (address v2,, address v3) = market.collections();
        roundTrip(v2, reissued, 0.05 ether);
        roundTrip(v3, 1, 0);
    }

    function test_mainnet() public {
        vm.createSelectFork("https://eth.drpc.org");
        market = new PoidhMarket();
        (,, address v3) = market.collections();
        roundTrip(v3, 1, 0);
    }

    /// Deploys the reissue through the CREATE2 factory, as the deploy script does, mints it all, returns one token id.
    /// Once the real one is live at that address, uses it as is.
    function deployReissue(string memory chain) internal returns (uint256) {
        DeployReissue d = new DeployReissue();
        (address original, address receiver, PoidhV2Reissue.Copy[][] memory batches) = d.load(chain);
        if (d.predict(chain).code.length != 0) return batches[0][0].id;
        bytes memory init =
            abi.encodePacked(type(PoidhV2Reissue).creationCode, abi.encode(original, chain, receiver, d.hashes(batches)));
        (bool ok,) = CREATE2_FACTORY.call(abi.encodePacked(bytes32(0), init));
        require(ok);
        PoidhV2Reissue r = PoidhV2Reissue(d.predict(chain));
        for (uint256 i; i < batches.length; ++i) r.mint(batches[i]);
        return batches[0][0].id;
    }

    function roundTrip(address nft, uint256 id, uint256 royalty) internal {
        address seller = INFT(nft).ownerOf(id);
        uint256 before = market.owed(seller);
        vm.startPrank(seller);
        INFT(nft).approve(address(market), id);
        uint256 listing = market.list(nft, id, 1 ether);
        market.cancel(listing);
        assertEq(INFT(nft).ownerOf(id), seller);
        INFT(nft).approve(address(market), id);
        listing = market.list(nft, id, 1 ether);
        vm.stopPrank();
        assertEq(INFT(nft).ownerOf(id), address(market));
        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        market.buy{value: 1 ether}(listing);
        assertEq(INFT(nft).ownerOf(id), buyer);
        assertEq(market.owed(seller) - before, 1 ether - royalty);
        address payout = makeAddr("payout");
        vm.prank(seller);
        market.withdraw(payout);
        assertEq(payout.balance, before + 1 ether - royalty);
        vm.deal(payout, 0);
    }
}
