"""Export edition metadata only, with the same pins as the native SQLite builder."""
import importlib.util,json
from pathlib import Path
here=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("builder",here/"build-train-lookup-snapshots.py")
builder=importlib.util.module_from_spec(spec);spec.loader.exec_module(builder)
rows=[dict(day=d,commit=c,bytes=r[0],sha256=r[2]) for _,d,c,r,_ in builder.PINNED]
(here.parent/"Web/data/timetable-editions.json").write_text(json.dumps(rows,indent=2)+"\n")
