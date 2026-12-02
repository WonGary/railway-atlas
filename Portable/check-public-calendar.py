"""Verify public calendar matching against synthetic edge cases and published MTR service days."""
import datetime as dt
import hashlib
import importlib.util
import json
import sqlite3
import sys
from pathlib import Path

spec=importlib.util.spec_from_file_location("build_calendar",Path(__file__).with_name("build-passport-calendar.py"))
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
base=dt.date(2025,12,29);end=dt.date(2026,1,9)
days=[base+dt.timedelta(days=i) for i in range((end-base).days)]
def selected(rule):
    return [d.isoformat() for b,d in zip(m.calendar(rule,base,end),days) if b=="1"]
assert selected("251230-31|260102-03|05")==["2025-12-30","2025-12-31","2026-01-02","2026-01-03","2026-01-05"]
assert selected("w24&251230-260101")==["2025-12-30","2026-01-01"]
assert selected("b01")==selected("双") and selected("b10")==selected("单")
assert set(selected("!w24"))==set(selected(""))-set(selected("w24"))
try:m.calendar("x",base,end)
except ValueError:pass
else: raise AssertionError("unknown masks must not mean daily")
assert m.timetable([["甲","","23:58"],["乙","2","3"],["丙","8"]],{})==[["甲",None,1438],["乙",1440,1443],["丙",1451,None]]
assert m.names(["62000K165201","K1649"])==["K1649","K1652"]
assert m.names(["390000484300","4843"])==["4843"]
archive=Path(sys.argv[1]).resolve()
with sqlite3.connect(archive.as_uri()+"?mode=ro&immutable=1",uri=True) as db:
    assert db.execute("pragma integrity_check").fetchone()==("ok",)
    assert db.execute("pragma user_version").fetchone()==(2,)
    rows=db.execute("SELECT s.code,s.days,s.notice,p.calls FROM service s JOIN patterns p ON p.id=s.pattern WHERE s.code in ('G895','G896') AND s.base='2026-01-26'").fetchall()
    assert {r[0] for r in rows}=={"G895","G896"}
    for code,mask,notice,raw in rows:
        calls=json.loads(raw)
        assert calls[0][0]!=calls[-1][0] and "MTR PR-26-004" in notice
        assert mask[:14]=="01110000111000"
    for (mask,) in db.execute("SELECT DISTINCT days FROM service"):
        assert 0<len(mask)<=200 and set(mask)<={"0","1"} and "1" in mask
print("PASS: calendar boundaries, weekday, exception, alternate days, midnight, aliases, MTR positive and negative days, every indexed date mask")
