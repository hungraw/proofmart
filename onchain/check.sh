#!/bin/sh
# Builds for a local anvil, deploys there and checks html() returns out/packed.html byte for byte.
set -e
cd "$(dirname "$0")"
anvil --silent --code-size-limit 24576 --port 8599 & A=$!; trap 'kill $A' EXIT; sleep 1
R=http://127.0.0.1:8599; K=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
uv run build.py "$(cast compute-address 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 --nonce 0 | awk '{print $NF}')"
cast send -q -r $R --private-key $K --create 0x$(cat out/chunk.init)
cast send -q -r $R --private-key $K --create 0x$(cat out/server.init)
S=$(cast compute-address 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 --nonce 1 | awk '{print $NF}')
cast call -r $R $S 'html()(string)' --json | python3 -c "import json,sys; assert json.load(sys.stdin)[0]==open('out/packed.html').read(); print('html() matches out/packed.html')"
