// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

/// Stand-in for a poidh collection, etched at its real address. Royalty: 5% to SAFE, like v1 and v2.
contract MockNFT is ERC721("mock", "M") {
    address constant SAFE = address(0x5AFE);

    function mint(address to, uint256 id) external {
        _mint(to, id);
    }

    function royaltyInfo(uint256, uint256 price) external pure returns (address, uint256) {
        return (SAFE, price * 500 / 10000);
    }
}
