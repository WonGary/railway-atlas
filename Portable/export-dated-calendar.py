"""Publish only source pins, period boundaries and operator exceptions, never raw timetables."""
import json
import runpy
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
pins = runpy.run_path(str(here / "fetch-calendar-archive.py"))
build = runpy.run_path(str(here / "build-passport-calendar.py"))
archive = Path(sys.argv[1])
files = {}
receipt = json.loads((archive / "source.json").read_bytes())
if receipt["commit"] != pins["COMMIT"]:
    raise ValueError("calendar revision mismatch")
for name, (length, blob) in pins["FILES"].items():
    entry = receipt["files"][name]
    import gzip, hashlib
    with gzip.open(archive / (name + ".gz"), "rb") as f:
        data = pins["verified"](name, f.read(length + 1))
    sha = hashlib.sha256(data).hexdigest()
    if sha != entry["sha256"]:
        raise ValueError(name)
    files[name] = {"bytes": length, "blob": blob, "sha256": sha}
catalog = dict(repository=receipt["repository"], commit=pins["COMMIT"], files=files,
               boundaries=[build["calday"](s).isoformat() for s in build["PERIODS"]],
               bulletins=json.loads((here / "calendar-bulletins.json").read_bytes()))
(here.parent / "Web/data/dated-calendar.json").write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n")
