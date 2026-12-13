// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {PoidhMarket} from "../src/PoidhMarket.sol";
import {MockNFT} from "./mocks/MockNFT.sol";

contract Reenter {
    PoidhMarket market;
    bytes public reason;

    constructor(PoidhMarket m) {
        market = m;
    }

    receive() external payable {
        try market.withdraw(address(this)) {} catch (bytes memory r) { reason = r; }
    }

    function pull() external {
        market.withdraw(address(this));
    }
}

contract PoidhMarketTest is Test {
    PoidhMarket market;
    MockNFT royal; // the v2 reissue on Base
    MockNFT v3;
    address seller = makeAddr("seller");
    address buyer = makeAddr("buyer");
    address constant SAFE = address(0x5AFE);

    function setUp() public {
        vm.chainId(8453);
        market = new PoidhMarket();
        (address a,, address p) = market.collections();
        vm.etch(a, address(new MockNFT()).code);
        vm.etch(p, address(new MockNFT()).code);
        royal = MockNFT(a);
        v3 = MockNFT(p);
        royal.mint(seller, 1);
        v3.mint(seller, 1);
        vm.deal(buyer, 10 ether);
    }

    function listAs(address who, MockNFT nft, uint256 tokenId, uint96 price) internal returns (uint256 id) {
        vm.startPrank(who);
        nft.approve(address(market), tokenId);
        id = market.list(address(nft), tokenId, price);
        vm.stopPrank();
    }

    function test_saleCreditsSellerAndSafeThenWithdraws() public {
        uint256 id = listAs(seller, royal, 1, 1 ether);
        assertEq(royal.ownerOf(1), address(market));
        vm.prank(buyer);
        market.buy{value: 1 ether}(id);
        assertEq(royal.ownerOf(1), buyer);
        assertEq(market.owed(seller), 0.95 ether);
        assertEq(market.owed(SAFE), 0.05 ether);
        vm.prank(seller);
        market.withdraw(seller);
        assertEq(seller.balance, 0.95 ether);
        assertEq(market.owed(seller), 0);
    }

    function test_refusedPayoutKeepsTheCredit() public {
        uint256 id = listAs(seller, v3, 1, 1 ether);
        vm.prank(buyer);
        market.buy{value: 1 ether}(id);
        vm.prank(seller);
        vm.expectRevert(PoidhMarket.SendFailed.selector);
        market.withdraw(address(v3)); // a contract with no receive function
        assertEq(market.owed(seller), 1 ether);
    }

    function test_v3PaysNoRoyalty() public {
        uint256 id = listAs(seller, v3, 1, 1 ether);
        vm.prank(buyer);
        market.buy{value: 1 ether}(id);
        assertEq(market.owed(seller), 1 ether);
        assertEq(market.owed(SAFE), 0);
    }

    function test_buyNeedsTheExactPrice() public {
        uint256 id = listAs(seller, royal, 1, 1 ether);
        vm.startPrank(buyer);
        vm.expectRevert(PoidhMarket.WrongPrice.selector);
        market.buy{value: 0.99 ether}(id);
        vm.expectRevert(PoidhMarket.WrongPrice.selector);
        market.buy{value: 1.01 ether}(id);
    }

    function test_oldIdCannotBuyARelist() public {
        uint256 first = listAs(seller, royal, 1, 1 ether);
        vm.prank(seller);
        market.cancel(first);
        assertEq(royal.ownerOf(1), seller);
        uint256 second = listAs(seller, royal, 1, 1 ether);
        assertTrue(first != second);
        vm.prank(buyer);
        vm.expectRevert(PoidhMarket.NotListed.selector);
        market.buy{value: 1 ether}(first);
    }

    function test_onlyTheSellerCancels() public {
        uint256 id = listAs(seller, royal, 1, 1 ether);
        vm.prank(buyer);
        vm.expectRevert(PoidhMarket.NotSeller.selector);
        market.cancel(id);
    }

    function test_rejectsUnsupportedAndZeroCollection() public {
        // royaltyB is zero on Base, so address(0) must not count as supported
        vm.expectRevert(PoidhMarket.UnsupportedCollection.selector);
        market.list(address(0), 1, 1 ether);
        MockNFT other = new MockNFT();
        vm.expectRevert(PoidhMarket.UnsupportedCollection.selector);
        market.list(address(other), 1, 1 ether);
    }

    function test_cannotListAnNftYouDoNotHold() public {
        listAs(seller, royal, 1, 1 ether);
        vm.prank(buyer);
        vm.expectRevert(); // the market holds it now
        market.list(address(royal), 1, 1 wei);
    }

    function test_indexStaysConsistentAfterRemovals() public {
        royal.mint(seller, 2);
        royal.mint(seller, 3);
        uint256 a = listAs(seller, royal, 1, 1 ether);
        uint256 b = listAs(seller, royal, 2, 2 ether);
        vm.warp(1_800_000_000);
        uint256 c = listAs(seller, royal, 3, 3 ether);
        vm.prank(buyer);
        market.buy{value: 1 ether}(a); // the tail (c) moves into slot 0
        (uint256 total, PoidhMarket.Row[] memory rows) = market.activeListings(0, 10);
        assertEq(total, 2);
        assertEq(rows[0].id, c);
        assertEq(rows[0].listedAt, 1_800_000_000); // the sort key for "newest" across chains
        assertEq(rows[1].id, b);
        vm.prank(seller);
        market.cancel(c); // the last remaining listing must still be removable
        (uint256 id,, uint96 price) = market.getListing(address(royal), 2);
        assertEq(id, b);
        assertEq(price, 2 ether);
        (id,,) = market.getListing(address(royal), 3);
        assertEq(id, 0);
        (total, rows) = market.activeListings(0, 10);
        assertEq(total, 1);
        assertEq(rows.length, 1);
        (total, rows) = market.activeListings(1, 10); // offset past the end
        assertEq(total, 1);
        assertEq(rows.length, 0);
        royal.mint(seller, 4);
        listAs(seller, royal, 4, 1 ether);
        (, rows) = market.activeListings(0, 1); // limit below the total
        assertEq(rows.length, 1);
    }

    function test_withdrawCannotBeReentered() public {
        Reenter r = new Reenter(market);
        royal.mint(address(r), 7);
        uint256 id = listAs(address(r), royal, 7, 1 ether);
        vm.prank(buyer);
        market.buy{value: 1 ether}(id);
        r.pull();
        // without the lock this would be NothingOwed
        assertEq(r.reason(), abi.encodeWithSelector(PoidhMarket.Reentered.selector));
    }

    function test_revertsOnAnUnsupportedChain() public {
        vm.chainId(10);
        vm.expectRevert(PoidhMarket.UnsupportedChain.selector);
        new PoidhMarket();
    }
}
