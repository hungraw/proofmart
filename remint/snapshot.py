"""Rebuilds the v2 reissue list from chain state at the snapshot (00:00 UTC, 12 Dec 2026).

Usage: python3 snapshot.py arbitrum|base  -> writes <chain>.json next to this file.
Rule: every accepted v2 claim NFT not held by the v2 bounty contract goes to its holder at the snapshot block.
"""
import json, pathlib, sys, time, urllib.request

if not __debug__:
    sys.exit("run without -O: the checks below are asserts")

SNAPSHOT = 1797033600  # 2026-12-12T00:00:00Z
V2_NFT = "0xddfb1a53e7b73dba09f79fca24765c593d447a80"
MULTICALL3 = "0xca11bde05977b3631167028862be2a173976ca11"
GATEWAY = "https://beige-impossible-dragon-883.mypinata.cloud/ipfs/"  # the gateway poidh itself uses
CHAINS = {
    "arbitrum": {"rpc": "https://arbitrum.gateway.tenderly.co", "core": "0x0aa50ce0d724cc28f8f7af4630c32377b4d5c27d"},
    "base": {"rpc": "https://mainnet.base.org", "core": "0xb502c5856f7244dccdd0264a541cc25675353d39",
             # another marketplace escrowed one token at the snapshot; its copy goes to the seller listed there
             "escrows": ["0xe0acce9a4f72cd4fd00f926aeed5f4f3cf2d0063"]},
}

chain = sys.argv[1]
cfg = CHAINS[chain]


def rpc(method, params):
    for attempt in range(6):
        req = urllib.request.Request(cfg["rpc"], json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                                     {"Content-Type": "application/json", "User-Agent": "curl/8"})
        try:
            res = json.load(urllib.request.urlopen(req, timeout=60))
            if "result" in res:
                return res["result"]
        except Exception:
            pass
        time.sleep(2 ** attempt)
    raise RuntimeError(f"{method} failed")


word = lambda n: "%064x" % n
def num(b, o):
    assert len(b) >= o + 32, "short answer"
    return int.from_bytes(b[o:o + 32], "big")
addr = lambda b, o: "0x" + b[o + 12:o + 32].hex()


def string(b, o):
    return b[o + 32:o + 32 + num(b, o)].decode()


# last block before the snapshot time
hi = int(rpc("eth_blockNumber", []), 16)
assert int(rpc("eth_getBlockByNumber", [hex(hi), False])["timestamp"], 16) > SNAPSHOT, "snapshot is in the future"
lo = 0
while hi - lo > 1:
    mid = (lo + hi) // 2
    if int(rpc("eth_getBlockByNumber", [hex(mid), False])["timestamp"], 16) < SNAPSHOT:
        lo = mid
    else:
        hi = mid
block = rpc("eth_getBlockByNumber", [hex(lo), False])
tag = block["number"]


def multicall(target, calls):
    """aggregate3 with allowFailure=false: any failed read stops the script."""
    head, body, offset = [], [], 32 * len(calls)
    for data in calls:
        data = bytes.fromhex(data)
        item = word(int(target, 16)) + word(0) + word(96) + word(len(data)) + (data + b"\0" * (-len(data) % 32)).hex()
        head.append(word(offset))
        body.append(item)
        offset += len(item) // 2
    out = bytes.fromhex(rpc("eth_call", [{"to": MULTICALL3, "data": "0x82ad56cb" + word(32) + word(len(calls)) + "".join(head) + "".join(body)}, tag])[2:])
    base = num(out, 0)
    results = []
    for i in range(num(out, base)):
        entry = base + 32 + num(out, base + 32 + 32 * i)
        data = entry + num(out, entry + 32)
        results.append(out[data + 32:data + 32 + num(out, data)])
    assert len(results) == len(calls), "answer count differs from the request"
    return results


def chunked(target, calls, size=100):
    return [r for s in range(0, len(calls), size) for r in multicall(target, calls[s:s + size])]


total = num(multicall(V2_NFT, ["18160ddd"])[0], 0)
ids = [num(r, 0) for r in chunked(V2_NFT, ["4f6ccce7" + word(i) for i in range(total)])]
owners = [addr(r, 0) for r in chunked(V2_NFT, ["6352211e" + word(i) for i in ids])]
held = [(i, o) for i, o in zip(ids, owners, strict=True) if o != cfg["core"]]

claims = chunked(cfg["core"], ["a888c2cd" + word(i) for i, _ in held])
uris = chunked(V2_NFT, ["c87b56dd" + word(i) for i, _ in held])
receiver = {addr(r, 0) for r in chunked(V2_NFT, ["2a55205a" + word(i) + word(10000) for i, _ in held])}
assert len(receiver) == 1, receiver

def image_of(uri):
    """An old v2 tokenURI points to a metadata file; the copy stores that file's image link. IPFS content never changes."""
    cid = uri.split("/ipfs/", 1)[1] if "/ipfs/" in uri else uri[7:] if uri.startswith("ipfs://") else None
    if not cid:
        return uri
    for attempt in range(6):
        try:
            res = urllib.request.urlopen(urllib.request.Request(GATEWAY + cid, headers={"User-Agent": "curl/8"}), timeout=60)
            if "json" not in res.headers.get("content-type", ""):
                return uri
            return json.load(res).get("image") or uri  # no image named: keep the original link
        except Exception as e:
            if getattr(e, "code", 0) in (400, 404, 422):
                return uri
            time.sleep(2 ** attempt)
    raise RuntimeError(f"metadata {uri} unreachable")


escape = lambda s: json.dumps(s, ensure_ascii=False)[1:-1]
copies = []
for (token, owner), c, u in zip(held, claims, uris, strict=True):
    # Claim(id, issuer, bountyId, bountyIssuer, name, description, createdAt, accepted)
    assert num(c, 0) == token and num(c, 224) == 1, f"claim {token} not accepted"
    if owner in cfg.get("escrows", []):
        owner = addr(multicall(owner, ["88700d1c" + word(int(V2_NFT, 16)) + word(token)])[0], 0)
        assert owner != "0x" + "0" * 40, f"no seller for {token}"
    copies.append({"to": owner, "id": token, "bountyId": num(c, 64), "name": escape(string(c, num(c, 128))),
                   "description": escape(string(c, num(c, 160))), "image": escape(image_of(string(u, num(u, 0))))})

out = {"chain": chain, "snapshot": SNAPSHOT, "block": int(tag, 16), "blockHash": block["hash"], "original": V2_NFT,
       "royaltyReceiver": receiver.pop(), "copies": sorted(copies, key=lambda c: c["id"])}
pathlib.Path(__file__).with_name(f"{chain}.json").write_text(json.dumps(out, indent=1, ensure_ascii=False) + "\n")
print(chain, "block", out["block"], "copies", len(copies), "holders", len({c["to"] for c in copies}))
