# Pins the page's Content-Security-Policy to hashes of its own inline style and script. Run after every edit.
import base64, hashlib, re, sys
from pathlib import Path

path = sys.argv[1] if len(sys.argv) > 1 else Path(__file__).with_name("index.html")
page = open(path).read()
def digest(tag):
    blocks = re.findall(rf"<{tag}>(.*?)</{tag}>", page, re.S)
    assert blocks
    return " ".join("'sha256-%s'" % base64.b64encode(hashlib.sha256(b.encode()).digest()).decode() for b in blocks)

policy = (f"default-src 'none'; script-src {digest('script')}; style-src {digest('style')}; img-src https: data: blob:; font-src data:; "
          "connect-src https: http://localhost:* http://127.0.0.1:*; base-uri 'none'; form-action 'none'")
page, n = re.subn(r'(<meta http-equiv="Content-Security-Policy" content=")[^"]*(">)', lambda m: m[1] + policy + m[2], page)
assert n == 1
open(path, "w").write(page)
