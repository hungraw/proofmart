# onchain

The app is also stored on Ethereum and served by the .wei gateway at [proofmart.id.wei.limo](https://proofmart.id.wei.limo).

Two contracts hold it. The page server answers `html()`: it keeps the first 24 KB of the deflated page in its own code and reads the rest from a data chunk contract. The page it returns is a small loader that inflates the app with the browser's `DecompressionStream` and writes it into the page.

## Build and check

Needs Node, [uv](https://docs.astral.sh/uv/) and Foundry.

```bash
npm install
./check.sh
```

`check.sh` builds for a local anvil chain, deploys both contracts there and confirms `html()` returns `out/packed.html` byte for byte. Open `out/packed.html` from a local server to see exactly what the gateway will serve.

## Deploy

The data chunk is deployed first, so the server can hard-code its address.

```bash
R=https://ethereum-rpc.publicnode.com
ME=$(cast wallet address --account poidh-deployer --password "$(security find-generic-password -s poidh-deployer -w)")
N=$(cast nonce -r $R $ME)
uv run build.py $(cast compute-address $ME --nonce $N | awk '{print $NF}')
cast send -r $R --account poidh-deployer --password "$(security find-generic-password -s poidh-deployer -w)" --create 0x$(cat out/chunk.init)
cast send -r $R --account poidh-deployer --password "$(security find-generic-password -s poidh-deployer -w)" --create 0x$(cat out/server.init)
S=$(cast compute-address $ME --nonce $((N+1)) | awk '{print $NF}')
cast call -r $R $S 'html()(string)' --json | python3 -c "import json,sys; assert json.load(sys.stdin)[0]==open('out/packed.html').read(); print('html() matches')"
```

Send nothing else from the deploy key between the two sends: the server hard-codes the chunk's address, which depends on the nonce. If the chunk send fails or is replaced, start again from `build.py`.

Only once `html()` matches, open `https://$S.wei.limo` and check it, then point the name at the new server: on the Wei Name Service contract `0x0000000000696760E15f265e828DB644A0c242EB`, call `setAddr(tokenId, server)`. The old server stays readable at its `0x…wei.limo` address.
