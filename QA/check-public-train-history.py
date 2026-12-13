"""Read-only acceptance for the public archive and its browser projection."""
import hashlib
import json
import sqlite3
import sys
from pathlib import Path

root=Path(sys.argv[1] if len(sys.argv)>1 else "Web/data/train-history").resolve()
def read(name): return json.loads((root/name).read_bytes())
meta=read("manifest.json"); db=root/"train-history.sqlite"
assert db.stat().st_size==meta["bytes"]
assert hashlib.sha256(db.read_bytes()).hexdigest()==meta["sha256"]
con=sqlite3.connect(db.as_uri()+"?mode=ro",uri=True)
assert con.execute("PRAGMA integrity_check").fetchall()==[("ok",)]
assert not con.execute("PRAGMA foreign_key_check").fetchall()
assert {r[0] for r in con.execute("SELECT name FROM sqlite_schema WHERE type='table'")}=={"edition","service","service_day","stop"}
assert not con.execute("SELECT 1 FROM service JOIN edition ON edition.id=service.edition_id WHERE edition.mode='link' LIMIT 1").fetchall()
assert not con.execute("SELECT 1 FROM service_day JOIN edition ON edition.id=service_day.edition_id WHERE edition.mode!='upstream-feed' LIMIT 1").fetchall()

def stored(code,day):
    return con.execute("""SELECT s.variant,p.station,p.arrival_min,p.departure_min FROM service s
        JOIN edition e ON e.id=s.edition_id JOIN stop p ON p.service_id=s.id WHERE s.code=?
        AND ((s.calendar_id IS NULL AND coalesce(s.table_as_of,e.day)=?)
        OR EXISTS(SELECT 1 FROM service_day d WHERE d.edition_id=e.id AND d.calendar_id=s.calendar_id AND d.day=?))
        ORDER BY s.variant,p.seq""",(code,day,day)).fetchall()
def names(code,day):return [r[1] for r in stored(code,day)]
assert names("T97","2010-11-29")==["北京西","郑州","武昌","长沙","广州东","九龙"]
assert stored("T97","2010-11-29")[-1][2]==24*60+12*60+56
assert not names("G337","2010-11-29")
g=stored("G337","2026-11-24")
assert (g[0][1],g[0][3],g[-1][1],g[-1][2])==("北京西",16*60+55,"南昌西",22*60+53)
ids={e["id"] for e in read("editions.json")}; assert ids=={r[0] for r in con.execute("SELECT id FROM edition")}
browser_days=read("calendars.json"); seen=set()
for i in range(32):
    for code,rows in read(f"by-code/{i:02}.json").items():
        assert sum(code.encode("ascii"))%32==i
        for edition,variant,asof,cal,calls in rows:
            key=edition,code,variant
            assert key not in seen; seen.add(key)
            row=con.execute("SELECT id,table_as_of,calendar_id FROM service WHERE edition_id=? AND code=? AND variant=?",key).fetchone()
            assert row and tuple(row[1:])==(asof,cal)
            assert list(map(tuple,calls))==con.execute("SELECT station,arrival_min,departure_min FROM stop WHERE service_id=? ORDER BY seq",(row[0],)).fetchall()
assert len(seen)==con.execute("SELECT count(*) FROM service").fetchone()[0]
assert {(k,day) for k,days in browser_days.items() for day in days}==set(con.execute("SELECT edition_id||':'||calendar_id,day FROM service_day"))
print("PASS: integrity, source separation, two dated controls and all browser variants:",len(seen))
