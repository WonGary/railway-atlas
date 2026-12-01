"""Build a reproducible, allowlisted Edge ZIP. No local ledger, fixtures or map data."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

root = Path(__file__).resolve().parents[1]
source = root / "BrowserExtensions/12306-points"
version = json.loads((source / "manifest.json").read_text())["version"]
dest = (Path(sys.argv[1]) if len(sys.argv) == 2 else root / "dist") / f"railway-passport-points-{version}.zip"
dest.parent.mkdir(parents=True, exist_ok=True)
files = ["manifest.json", "background.js", "ledger.js", "panel.js", "README.md", "LICENSE"]
with zipfile.ZipFile(dest, "x") as z:
    for name in files:
        path = (root if name == "LICENSE" else source) / name
        info = zipfile.ZipInfo("12306-points/" + name, (2026, 1, 1, 0, 0, 0))
        info.create_system = 3
        info.external_attr = 0o100644 << 16
        z.writestr(info, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
print(hashlib.sha256(dest.read_bytes()).hexdigest(), dest.name)
