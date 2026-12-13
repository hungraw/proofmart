"""Checks a deployed reissue against <chain>.json: every owner, every token's metadata, the royalty, and that minting is closed.

Usage: python3 verify.py arbitrum|base <reissue address> <rpc url> [--images]
"""
import base64, json, pathlib, sys, urllib.request

if not __debug__:
    sys.exit("run without -O: the checks below are asserts")

chain, reissue, url = sys.argv[1:4]
snap = json.loads(pathlib.Path(__file__).with_name(f"{chain}.json").read_text())
word = lambda n: "%064x" % n


def call(data):
    req = urllib.request.Request(url, json.dumps({"jsonrpc": "2.0", "id": 1, "method": "eth_call", "params": [{"to": reissue, "data": "0x" + data}, "latest"]}).encode(),
                                 {"Content-Type": "application/json", "User-Agent": "curl/8"})
    return bytes.fromhex(json.load(urllib.request.urlopen(req, timeout=60))["result"][2:])


num = lambda b, o=0: int.from_bytes(b[o:o + 32], "big")
assert "0x" + call("46c715fa")[12:32].hex() == snap["original"], "original"  # original()
chain_name = call("c763e5a1")  # chain()
assert chain_name[64:64 + num(chain_name, 32)].decode() == chain, "chain"
assert num(call("ecc59a5f")) == num(call("06f13056")) == -(-len(snap["copies"]) // 40), "minting not closed"  # mintedBatches() == batchCount() == batches in the list
receiver = "0x" + call("2a55205a" + word(snap["copies"][0]["id"]) + word(10000))[12:32].hex()
assert receiver == snap["royaltyReceiver"] and num(call("2a55205a" + word(1) + word(10000)), 32) == 500, "royalty"

unescape = lambda s: json.loads('"' + s + '"')
bad_images = []
for c in snap["copies"]:
    assert "0x" + call("6352211e" + word(c["id"]))[12:32].hex() == c["to"], f"owner of {c['id']}"
    raw = call("c87b56dd" + word(c["id"]))
    uri = raw[64:64 + num(raw, 32)].decode()
    meta = json.loads(base64.b64decode(uri.removeprefix("data:application/json;base64,")))
    assert (meta["name"], meta["description"], meta["image"]) == tuple(unescape(c[k]) for k in ("name", "description", "image")), c["id"]
    assert meta["external_url"] == f"https://poidh.xyz/{chain}/bounty/{c['bountyId']}", c["id"]
    assert meta["attributes"] == [{"trait_type": "original", "value": f"poidh v2 #{c['id']}"}, {"trait_type": "bounty", "value": c["bountyId"]}]
    if "--images" in sys.argv:
        img = meta["image"]
        try:
            urllib.request.urlopen(urllib.request.Request(img, method="HEAD", headers={"User-Agent": "curl/8"}), timeout=30)
        except Exception:
            bad_images.append((c["id"], img))
print(chain, "ok:", len(snap["copies"]), "copies match, royalty 5% to", receiver, "minting closed")
if bad_images:
    print(len(bad_images), "images did not load:", bad_images)
