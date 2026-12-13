// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @title poidh v2 reissue
/// @notice Copies of the accepted poidh v2 claim NFTs, minted to their holders at the snapshot.
/// The list is fixed at deploy as one hash per batch: anyone can mint the next batch, nobody can change it.
contract PoidhV2Reissue is ERC721, ERC2981 {
    struct Copy {
        address to;
        uint256 id;
        uint256 bountyId;
        string name; // the strings are stored JSON-escaped
        string description;
        string image;
    }

    struct Meta {
        uint256 bountyId;
        string name;
        string description;
        string image;
    }

    /// @notice The old v2 collection these tokens copy, with the same token ids.
    address public immutable original;
    /// @notice "arbitrum" or "base", used in each token's poidh.xyz bounty link.
    string public chain;
    /// @notice keccak256(abi.encode(Copy[])) of each batch, in mint order.
    bytes32[] public batches;
    /// @notice Index of the next batch to mint; equals batches.length once minting is closed.
    uint256 public mintedBatches;

    mapping(uint256 => Meta) private meta;

    error WrongBatch();

    constructor(address original_, string memory chain_, address royaltyReceiver, bytes32[] memory batches_)
        ERC721("pics or it didnt happen", "POIDH V2")
    {
        original = original_;
        chain = chain_;
        batches = batches_;
        _setDefaultRoyalty(royaltyReceiver, 500);
    }

    /// @notice Mints the next batch. Reverts unless it is exactly the published batch.
    function mint(Copy[] calldata copies) external {
        // reading past the last batch panics, so minting closes for good after it
        if (keccak256(abi.encode(copies)) != batches[mintedBatches++]) revert WrongBatch();
        for (uint256 i; i < copies.length; ++i) {
            Copy calldata c = copies[i];
            // forge-lint: disable-next-line(unsafe-oz-erc721-mint) no holder code runs, so none can block the airdrop
            _mint(c.to, c.id);
            meta[c.id] = Meta(c.bountyId, c.name, c.description, c.image);
        }
    }

    function batchCount() external view returns (uint256) {
        return batches.length;
    }

    function tokenURI(uint256 id) public view override returns (string memory) {
        _requireOwned(id);
        Meta storage m = meta[id];
        string memory bounty = Strings.toString(m.bountyId);
        return string.concat(
            "data:application/json;base64,",
            Base64.encode(
                bytes(
                    string.concat(
                        '{"name":"', m.name,
                        '","description":"', m.description,
                        '","image":"', m.image,
                        '","external_url":"https://poidh.xyz/', chain, "/bounty/", bounty,
                        '","attributes":[{"trait_type":"original","value":"poidh v2 #', Strings.toString(id),
                        '"},{"trait_type":"bounty","value":', bounty, "}]}"
                    )
                )
            )
        );
    }

    function supportsInterface(bytes4 id) public view override(ERC721, ERC2981) returns (bool) {
        return super.supportsInterface(id);
    }
}
