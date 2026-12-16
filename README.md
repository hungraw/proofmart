<br>

<h1 align="center">proofmart</h1>

<p align="center">Buy and sell the winning photos of <a href="https://poidh.xyz">poidh</a> bounties on Arbitrum, Base and Ethereum.</p>

<p align="center"><a href="https://proofmart.pages.dev"><b>Open the app</b></a> · <a href="https://proofmart.id.wei.limo">served from Ethereum</a></p>

<br>

<p align="center"><img src=".github/cover.png" alt="The marketplace showing listed poidh NFTs" width="880"></p>

## Use it

- Connect a wallet and buy any listing. The NFT arrives in the same transaction.
- To sell, open "yours", set a price and approve that one NFT. It waits in the market until it sells or you cancel.
- Sale proceeds and royalties collect in the market until you press "withdraw".

## How it works

- One contract per chain, at the same address on all three: `0x982FdB7FF3D14a9196f1Db143AE505715E1F9C61`.
- No admin, proxy, pause or market fee. Nobody, including us, can move a listed NFT or a seller's ETH.
- Fixed prices. Listing moves the NFT into escrow, buying pays the exact price, cancelling returns the NFT.
- Payments are pulled: a sale credits the seller and the royalty receiver, and each withdraws on their own.
- Royalties follow each collection's ERC-2981 setting: 5% to poidh on v1 and v2, none on v3.
- Only poidh collections can be listed:

| Network | v1 | v2 | v3 |
|---|---|---|---|
| Arbitrum | `0xdfFE8A4a4103f968Ffd61fd082D08c41dCf9b940` | `0xb6D8Bb6A1AF532059fEf73ca7DecA20Dc2B501b2` | `0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A` |
| Base | | `0x28ca8A9686296cBc0848a4Ae0C020e28d9bC8dA2` | `0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A` |
| Ethereum | | | `0x9c5F45D5e1382e4058D334d93C6c01442012a4D9` |

### poidh v2

v2 trades through a one-time copy of the v2 collection, agreed with poidh. Every v2 NFT held at 00:00 UTC on 12 December 2026 was copied to its holder with the same token id, name, description and image. A v2 NFT moved after that time gets no copy. The copy contract has no owner and cannot mint more.

## Build your own frontend

Everything the app shows comes from the contracts, so another page needs no server of ours.

- `activeListings(offset, limit)` returns the total and a page of rows: id, seller, price in wei, collection, `listedAt` (a timestamp) and token id.
- `list(collection, tokenId, price)` after `approve(market, tokenId)`. `buy(id)` with exactly `price` wei. `cancel(id)` by the seller.
- `owed(account)` and `withdraw(to)` for sale proceeds and royalties.
- While an NFT is listed, its `ownerOf` is the market. `getListing(collection, tokenId)` gives the real seller.
- Events: `Listed`, `Sold`, `Cancelled`, `Withdrawn`.

## Without the app

Your NFT and ETH never depend on this page. On the chain's block explorer, open the market contract:

1. NFT back: read `getListing` with the collection and token id, then call `cancel` with the id it returns.
2. ETH out: read `owed` with your address, then call `withdraw` with the address to pay.

Send NFTs to the market only through `list`. An NFT transferred to it directly cannot be recovered, as nothing in the contract can move it.

## Develop

```bash
cd contracts && forge test
```

```bash
FOUNDRY_PROFILE=fork forge test
```

The fork tests list, cancel, buy and withdraw against the real collections on all three chains. `remint/` holds the v2 snapshot script, the copy lists and a checker for the deployed copies.

The app is one file, `app/index.html`. It loads each network's listings in one request by running `contracts/src/ListingsReader.sol` in an `eth_call` with a state override, without deploying it. After changing the reader, paste this output (run in `contracts/`) into `READER`, then run `python3 app/csp.py`, which also has to run after any edit to the page.

```bash
forge inspect ListingsReader deployedBytecode --optimize
```

### Deploy

Both contracts deploy through the CREATE2 factory with salt 0, so their addresses are known in advance (`predict()` in each script).

```bash
forge script script/DeployMarket.s.sol --rpc-url <rpc> --account <keystore> --broadcast
```

The reissue mints in batches of 40 and resumes where it stopped. On Arbitrum, create it first, as forge estimates the mints against the live chain, where the contract does not exist yet:

1. Run `script/DeployReissue.s.sol` without `--broadcast`.
2. Send the first transaction in `broadcast/DeployReissue.s.sol/42161/dry-run/run-latest.json` to the factory with `cast send`.
3. Run the script again with `--broadcast --gas-estimate-multiplier 105`. It finds the contract and only mints.

The app is static. `app/_headers` stops other sites framing it on Cloudflare Pages.

```bash
npx wrangler pages deploy app --project-name proofmart
```

The same page is stored on Ethereum and served by the .wei gateway. `onchain/` builds, checks and deploys that copy.

## Licence

MIT. Geist and Geist Mono are embedded under the SIL Open Font License 1.1.
