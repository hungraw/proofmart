// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

interface IERC721 {
    function transferFrom(address from, address to, uint256 tokenId) external;
}

interface IERC2981 {
    function royaltyInfo(uint256 tokenId, uint256 price) external view returns (address receiver, uint256 amount);
}

/// @title poidh marketplace
/// @notice Escrow marketplace for poidh claim NFTs. No owner, no fee, no upgrade.
/// A listed NFT is held here until it is bought or cancelled. Sale proceeds and royalties are withdrawn by their owners.
contract PoidhMarket {
    struct Listing {
        address seller;
        uint96 price;
        address collection;
        uint48 slot; // index in `active`
        uint48 listedAt;
        uint256 tokenId;
    }

    struct Row {
        uint256 id;
        address seller;
        uint96 price;
        address collection;
        uint48 listedAt;
        uint256 tokenId;
    }

    /// Collections paying an ERC-2981 royalty on this chain (zero when unused).
    address internal immutable royaltyA;
    address internal immutable royaltyB;
    /// The v3 collection on this chain, which pays no royalty.
    address internal immutable plain;

    /// @notice Listing by id. A zero seller means no listing.
    mapping(uint256 => Listing) public listings;
    mapping(address => mapping(uint256 => uint256)) internal listingOf;
    uint256[] internal active;
    /// @notice ETH each account can withdraw.
    mapping(address => uint256) public owed;
    /// Number of listings ever made; keeps every listing id unique, so a cancelled id never buys a relist.
    uint48 internal nonce;
    bool transient locked;

    event Listed(uint256 indexed id, address indexed seller, address indexed collection, uint256 tokenId, uint256 price);
    event Cancelled(uint256 indexed id);
    event Sold(uint256 indexed id, address indexed buyer, uint256 royalty);
    event Withdrawn(address indexed account, address to, uint256 amount);

    error UnsupportedChain();
    error UnsupportedCollection();
    error ZeroPrice();
    error NotListed();
    error WrongPrice();
    error NotSeller();
    error NothingOwed();
    error ZeroAddress();
    error SendFailed();
    error Reentered();

    modifier lock() {
        if (locked) revert Reentered();
        locked = true;
        _;
        locked = false;
    }

    constructor() {
        if (block.chainid == 42161) {
            royaltyA = 0xdfFE8A4a4103f968Ffd61fd082D08c41dCf9b940; // poidh v1
            royaltyB = 0xb6D8Bb6A1AF532059fEf73ca7DecA20Dc2B501b2; // poidh v2 reissue
            plain = 0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A; // poidh v3
        } else if (block.chainid == 8453) {
            royaltyA = 0x28ca8A9686296cBc0848a4Ae0C020e28d9bC8dA2; // poidh v2 reissue
            plain = 0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A; // poidh v3
        } else if (block.chainid == 1) {
            plain = 0x9c5F45D5e1382e4058D334d93C6c01442012a4D9; // poidh v3
        } else {
            revert UnsupportedChain();
        }
    }

    /// @notice Lists an NFT for `price` wei. Approve this market for the token first; it moves into escrow.
    function list(address collection, uint256 tokenId, uint96 price) external lock returns (uint256 id) {
        if (collection == address(0) || (collection != royaltyA && collection != royaltyB && collection != plain)) {
            revert UnsupportedCollection();
        }
        if (price == 0) revert ZeroPrice();
        uint48 n = ++nonce;
        id = uint256(keccak256(abi.encode(block.chainid, address(this), collection, tokenId, msg.sender, price, n)));
        listings[id] = Listing(msg.sender, price, collection, uint48(active.length), uint48(block.timestamp), tokenId);
        listingOf[collection][tokenId] = id;
        active.push(id);
        emit Listed(id, msg.sender, collection, tokenId, price);
        // reverts unless the caller owns the token, so a listed token is always held here
        IERC721(collection).transferFrom(msg.sender, address(this), tokenId);
    }

    /// @notice Buys listing `id`, paying exactly its price. The seller and any royalty receiver are credited.
    function buy(uint256 id) external payable lock {
        Listing memory l = listings[id];
        if (l.seller == address(0)) revert NotListed();
        if (msg.value != l.price) revert WrongPrice();
        (address receiver, uint256 royalty) = l.collection == royaltyA || l.collection == royaltyB
            ? IERC2981(l.collection).royaltyInfo(l.tokenId, l.price)
            : (address(0), 0);
        remove(id, l);
        owed[l.seller] += l.price - royalty; // reverts if a royalty ever exceeded the price
        if (royalty != 0) owed[receiver] += royalty;
        emit Sold(id, msg.sender, royalty);
        IERC721(l.collection).transferFrom(address(this), msg.sender, l.tokenId);
    }

    /// @notice Cancels your listing `id` and returns the NFT to you.
    function cancel(uint256 id) external lock {
        Listing memory l = listings[id];
        if (l.seller != msg.sender) revert NotSeller();
        remove(id, l);
        emit Cancelled(id);
        IERC721(l.collection).transferFrom(address(this), msg.sender, l.tokenId);
    }

    /// @notice Sends all ETH owed to the caller to `to`.
    function withdraw(address to) external lock {
        if (to == address(0)) revert ZeroAddress();
        uint256 amount = owed[msg.sender];
        if (amount == 0) revert NothingOwed();
        owed[msg.sender] = 0;
        emit Withdrawn(msg.sender, to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert SendFailed();
    }

    /// @notice The supported collections on this chain: two royalty-paying ones (zero when unused), then v3.
    function collections() external view returns (address royaltyCollection1, address royaltyCollection2, address v3Collection) {
        return (royaltyA, royaltyB, plain);
    }

    /// @notice The active listing for an NFT, or zeros when it is not listed.
    function getListing(address collection, uint256 tokenId)
        external
        view
        returns (uint256 id, address seller, uint96 price)
    {
        id = listingOf[collection][tokenId];
        Listing storage l = listings[id];
        return (id, l.seller, l.price);
    }

    /// @notice The number of active listings, and up to `limit` of them from `offset`. Order changes as listings end.
    function activeListings(uint256 offset, uint256 limit) external view returns (uint256 total, Row[] memory rows) {
        total = active.length;
        if (offset >= total) return (total, rows);
        uint256 n = total - offset;
        if (n > limit) n = limit;
        rows = new Row[](n);
        for (uint256 i; i < n; ++i) {
            uint256 id = active[offset + i];
            Listing storage l = listings[id];
            rows[i] = Row(id, l.seller, l.price, l.collection, l.listedAt, l.tokenId);
        }
    }

    function remove(uint256 id, Listing memory l) internal {
        uint256 last = active[active.length - 1];
        active[l.slot] = last;
        listings[last].slot = l.slot;
        active.pop();
        delete listings[id];
        delete listingOf[l.collection][l.tokenId];
    }
}
