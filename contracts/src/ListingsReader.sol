// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {PoidhMarket} from "./PoidhMarket.sol";

/// @notice Never deployed. The app places this runtime code at a made-up address with an eth_call state override,
/// so one round trip returns a page of listings with each token's tokenURI, claim and bounty, which would
/// otherwise take three dependent rounds. (A constructor would be simpler but caps its return at 24 KB.)
contract ListingsReader {
    /// @return total The market's number of active listings.
    /// @return rows Up to `limit` listings from `offset`.
    /// @return data For rows[i], data[3i..3i+2] are the raw return data of tokenURI, claims and bounties,
    /// empty when a call fails or the collection is not in `collections`.
    function read(PoidhMarket market, uint256 offset, uint256 limit, address[] calldata collections, address[] calldata cores)
        external
        view
        returns (uint256 total, PoidhMarket.Row[] memory rows, bytes[] memory data)
    {
        (total, rows) = market.activeListings(offset, limit);
        data = new bytes[](rows.length * 3);
        for (uint256 i; i < rows.length; ++i) {
            address core;
            for (uint256 j; j < collections.length; ++j) {
                if (collections[j] == rows[i].collection) {
                    core = cores[j];
                    break;
                }
            }
            if (core == address(0)) continue;
            uint256 tokenId = rows[i].tokenId;
            data[3 * i] = call(rows[i].collection, abi.encodeWithSignature("tokenURI(uint256)", tokenId));
            bytes memory claim = call(core, abi.encodeWithSignature("claims(uint256)", tokenId));
            data[3 * i + 1] = claim;
            if (claim.length < 96) continue;
            uint256 bountyId;
            assembly {
                bountyId := mload(add(claim, 96)) // third word: the claim's bounty id
            }
            data[3 * i + 2] = call(core, abi.encodeWithSignature("bounties(uint256)", bountyId));
        }
    }

    function call(address target, bytes memory payload) private view returns (bytes memory) {
        (bool ok, bytes memory ret) = target.staticcall(payload);
        return ok ? ret : bytes("");
    }
}
