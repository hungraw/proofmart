# /// script
# dependencies = ["fonttools", "brotli", "zopfli"]
# ///
# uv run build.py <chunk address>: builds the page server and data chunk for app/index.html into out/.
import base64, io, json, math, os, re, subprocess, sys, zlib
from pathlib import Path
from fontTools import subset
from fontTools.ttLib import TTFont
import zopfli.zopfli as Z

HERE = Path(__file__).parent
OUT = HERE / 'out'
SOLC = os.environ.get('SOLC') or Path.home() / 'Library/Application Support/svm/0.8.39/solc-0.8.39'
CHUNK = sys.argv[1]
OUT.mkdir(exist_ok=True)

# 1. Subset the inlined fonts to the characters the page uses; rarer characters in listing titles fall back to the system font.
page = (HERE.parent / 'app/index.html').read_text()
text = re.sub(r'data:font/woff2;base64,[A-Za-z0-9+/=]+', '', page)
chars = {chr(c) for c in range(32, 127)} | {c for c in text if ord(c) > 126}
def sub(b64):
    f = TTFont(io.BytesIO(base64.b64decode(b64)))
    o = subset.Options(); o.flavor = 'woff2'; o.layout_features = ['*']; o.name_IDs = []; o.notdef_outline = True; o.drop_tables += ['DSIG']
    s = subset.Subsetter(o); s.populate(unicodes=[ord(c) for c in chars]); s.subset(f)
    b = io.BytesIO(); f.flavor = 'woff2'; f.save(b); return base64.b64encode(b.getvalue()).decode()
page = re.sub(r'(url\(data:font/woff2;base64,)([A-Za-z0-9+/=]+)(\))', lambda m: m[1] + sub(m[2]) + m[3], page)
(OUT / 'fonts.html').write_text(page)

# 2. Minify, then re-pin the CSP hashes to the minified script and style.
subprocess.run(['node', HERE / 'minify.mjs', OUT / 'fonts.html', OUT / 'app.html'], check=True)
subprocess.run([sys.executable, HERE.parent / 'app/csp.py', OUT / 'app.html'], check=True)
html = (OUT / 'app.html').read_bytes()
assert html.count(b'<script') == 1, 'the loader splits the page at its only <script'

# 3. Deflate; the browser inflates it with DecompressionStream, which costs no gas.
d = Z.compress(html, numiterations=60, gzip_mode=0)[2:-4]
assert zlib.decompress(d, -15) == html

# 4. html() returns this shell: the deflated page as base64, and a loader that inflates and writes it.
LOADER = ("(async()=>{const s=document.scripts[0].text,b=Uint8Array.fromBase64?Uint8Array.fromBase64(s):Uint8Array.from(atob(s),c=>c.charCodeAt(0)),"
          "t=await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream('deflate-raw'))).text(),i=t.lastIndexOf('<script');"
          "document.open();document.write(t.slice(0,i));await new Promise(r=>{requestAnimationFrame(()=>setTimeout(r));setTimeout(r,100)});document.write(t.slice(i));document.close()})()")
pre = b'<!doctype html><script type=x>'
post = ('</script><script>' + LOADER + '</script>').encode()
(OUT / 'packed.html').write_bytes(pre + base64.b64encode(d) + post)

# 5. Page server (Yul): its own code holds the first K bytes, the chunk contract the rest; html() base64-encodes both.
N = len(d); B64 = 4 * math.ceil(N / 3); L = len(pre) + B64 + len(post); rem = N % 3
def yul(K):
    O = 0x80; D = O + 64 + ((L + 31) // 32) * 32 + 64
    pad = '' if rem == 0 else 'mstore8(sub(e,1),0x3d)' if rem == 2 else 'mstore8(sub(e,1),0x3d) mstore8(sub(e,2),0x3d)'
    return f'''object "P" {{
 code {{ datacopy(0, dataoffset("R"), datasize("R")) return(0, datasize("R")) }}
 object "R" {{
  code {{
   if iszero(eq(shr(224, calldataload(0)), 0x33c34ac3)) {{ revert(0,0) }}
   datacopy({D}, dataoffset("d"), {K})
   extcodecopy({CHUNK}, {D+K}, 1, {N-K})
   mstore({O}, 0x20) mstore({O+32}, {L})
   datacopy({O+64}, dataoffset("s"), {len(pre)})
   mstore(0x1f, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef")
   mstore(0x3f, "ghijklmnopqrstuvwxyz0123456789+/")
   let p := {O+64+len(pre)}
   let e := {O+64+len(pre)+B64}
   for {{ let i := {D-32} }} lt(p, e) {{ p := add(p, 4) }} {{
    i := add(i, 3)
    let x := mload(i)
    mstore8(0, mload(and(shr(18, x), 0x3f)))
    mstore8(1, mload(and(shr(12, x), 0x3f)))
    mstore8(2, mload(and(shr(6, x), 0x3f)))
    mstore8(3, mload(and(x, 0x3f)))
    mstore(p, mload(0))
   }}
   {pad}
   datacopy(e, add(dataoffset("s"), {len(pre)}), {len(post)})
   return({O}, {64+((L+31)//32)*32})
  }}
  data "s" hex"{(pre+post).hex()}"
  data "d" hex"{d[:K].hex()}"
 }}
}}'''
def compile(src):
    (OUT / 'P.yul').write_text(src)
    r = subprocess.run([SOLC, '--strict-assembly', '--optimize', '--bin', OUT / 'P.yul'], capture_output=True, text=True)
    if r.returncode: sys.exit(r.stderr)
    return r.stdout.strip().split('\n')[-1]
# Fill the server to the 24,576-byte code limit; the runtime size depends on K, so iterate.
K = 24000
for _ in range(6):
    bc = compile(yul(K)); rt = len(bc) // 2 - 12
    if rt == 24576: break
    K += 24576 - rt
assert rt == 24576 and K < N, (K, rt)
assert N - K + 1 <= 24576, f'page too big for one chunk by {N - K + 1 - 24576} bytes'
(OUT / 'server.init').write_text(bc)
(OUT / 'chunk.init').write_text('61%04x80600a3d393df300' % (N - K + 1) + d[K:].hex())
meta = dict(chunk=CHUNK, html=len(html), deflate=N, K=K, served=L, chunk_bytes=N - K + 1)
(OUT / 'meta.json').write_text(json.dumps(meta))
print(meta)
