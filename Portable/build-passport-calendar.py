"""Build a nationwide, read-only SQLite timetable index from pinned public sources. No passport input."""
import argparse
import collections
import csv
import datetime as dt
import functools
import gzip
import hashlib
import importlib.util
import io
import json
import re
import sqlite3
from pathlib import Path

spec = importlib.util.spec_from_file_location("public_sources", Path(__file__).with_name("fetch-calendar-archive.py"))
sources = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sources)

PERIODS = ("240410","240615","241011","250105","250410","250701","251011","260126","260415","260701")
NUMBER = re.compile(r"[A-Z]{0,3}[0-9]{1,6}")
CLOCK = re.compile(r"(?:[01]\d|2[0-3]):[0-5]\d")


def calday(s):
    if not re.fullmatch(r"\d{6}", s): raise ValueError("calendar date")
    return dt.date(2000+int(s[:2]), int(s[2:4]), int(s[4:]))


@functools.lru_cache(maxsize=8192)
def calendar(expr, base, end):
    """True bits refer to the originating day. Unsupported tokens never mean every day."""
    dates = [base+dt.timedelta(days=n) for n in range((end-base).days)]
    def parse(s):
        if not s: return [True]*len(dates)
        if s[0] in "!停": return [not b for b in parse(s[1:])]
        head, sep, rest = s.partition("&")
        if head in ("单","双") or re.fullmatch(r"b[01]+|w[1-7]+",head):
            def on(i,d):
                if head in ("单","双"): return i%2 == int(head=="单")
                if head[0]=="w": return str(d.isoweekday()) in head[1:]
                return head[-1-i%(len(head)-1)]=="1"
            return [bool(b and on(i,d)) for i,(d,b) in enumerate(zip(dates,parse(rest)))]
        if sep: raise ValueError("unexpected calendar prefix")
        inherited=base.strftime("%y%m%d"); ranges=[]
        for term in s.split("|"):
            elems=term.split("-")
            if len(elems)>2: raise ValueError("malformed interval")
            both=[]
            for suffix in elems:
                if len(suffix) not in (2,4,6) or not suffix.isascii() or not suffix.isdigit(): raise ValueError("date fragment")
                inherited=inherited[:-len(suffix)]+suffix
                both.append(calday(inherited))
            if both[-1]<both[0]: raise ValueError("backward dates")
            ranges.append((both[0],both[-1]))
        return [any(a<=d<=b for a,b in ranges) for d in dates]
    return "".join("1" if x else "0" for x in parse(expr))


def clock(s):
    if not CLOCK.fullmatch(s): raise ValueError("invalid clock")
    return int(s[:2])*60+int(s[3:])


def names(header):
    code=header[0][2:10].lstrip("0"); secondary=header[1]
    # The source prints only a changed suffix, and can carry the new full number.
    result={code}
    if NUMBER.fullmatch(secondary) and not (len(secondary)<len(code) and code.startswith(secondary)):
        if secondary.isdigit() and len(secondary)<len(code): result.add(code[:-len(secondary)]+secondary)
        else: result.add(secondary)
    return sorted(n for n in result if NUMBER.fullmatch(n))


def timetable(rows, stations):
    calls=[]; previous=None
    def add(s,t):
        if CLOCK.fullmatch(s):
            v=t//1440*1440+clock(s)
            return v+(1440 if v<t else 0)
        if not re.fullmatch(r"\d{1,4}",s): raise ValueError("invalid duration")
        return t+int(s)
    for r in rows:
        if not 2<=len(r)<=3: raise ValueError("stop fields")
        text=r[0]; name=stations.get(text,text if not text.isascii() else None)
        if not name or len(name)>80: raise ValueError("unknown station")
        dwell=r[2] if len(r)>2 else ""
        if previous is None:
            if calls or r[1] or not dwell: raise ValueError("missing start")
            a=None; d=clock(dwell)
        else:
            if not r[1]: raise ValueError("missing running time")
            a=add(r[1],previous); d=add(dwell,a) if dwell else None
            if a<=previous or (d or a)>14*1440: raise ValueError("non-monotonic or implausible time")
        calls.append([name,a,d]); previous=d
    if not 2<=len(calls)<=250 or calls[-1][2] is not None: raise ValueError("incomplete schedule")
    return calls


def read(folder,name):
    with gzip.open(folder/(name+".gz"), "rb") as f: buf=f.read(sources.FILES[name][0]+1)
    return sources.verified(name,buf).decode("utf-8-sig")


def build(folder, cr, path, retrieved):
    # New output only. Keep source files and refuse to overwrite an existing or partial index.
    with path.open("xb"): pass
    db=sqlite3.connect(path)
    db.executescript("""
      PRAGMA application_id=1380012865; PRAGMA user_version=2;
      CREATE TABLE public_meta(commit_id TEXT NOT NULL,retrieved TEXT NOT NULL);
      CREATE TABLE patterns(id INTEGER PRIMARY KEY,calls TEXT NOT NULL);
      CREATE TABLE service(code TEXT NOT NULL,base TEXT NOT NULL,days TEXT NOT NULL,pattern INTEGER NOT NULL,explicit INTEGER NOT NULL,notice TEXT NOT NULL);
      CREATE TABLE fare(code TEXT NOT NULL,edition TEXT NOT NULL,commit_id TEXT NOT NULL,calls TEXT NOT NULL,nondaily INTEGER NOT NULL);
      CREATE TABLE path_witness(code TEXT NOT NULL,edition TEXT NOT NULL,commit_id TEXT NOT NULL,nodes TEXT NOT NULL);
    """)
    db.execute("INSERT INTO public_meta VALUES (?,?)",(sources.COMMIT,retrieved))
    rows=csv.reader(io.StringIO(read(folder,"station.min.csv"))); groups=collections.defaultdict(set)
    for r in rows:
        if len(r)>=2: groups[r[1]].add(r[0])
    stations={k:next(iter(v)) for k,v in groups.items() if len(v)==1}
    notices=json.loads(Path(__file__).with_name("calendar-bulletins.json").read_bytes())
    bulletins={(b["period"],k):(b,rule) for b in notices for k,rule in b["services"].items()}
    pattern_ids={}; report={"periods":{},"fareEditions":{}}
    for i,period in enumerate(PERIODS[:-1]):
        base,end=map(calday,PERIODS[i:i+2]); items=set(); counts=collections.Counter()
        blocks=read(folder,f"cr{period}.min.csv").replace("\r\n","\n").strip().split("\n\n")
        for block in blocks:
            r=list(csv.reader(io.StringIO(block)))
            h=[x for x in r if x and re.fullmatch("[A-Za-z0-9]{12}",x[0])]
            t=[x for x in r if x and x not in h]
            if not h: continue
            counts["sourceServices"]+=len(h)
            try: calls=timetable(t,stations)
            except ValueError: counts["unusableTimesOrStations"]+=len(h); continue
            payload=json.dumps(calls,ensure_ascii=False,separators=(",",":"))
            if payload not in pattern_ids:
                k=len(pattern_ids)+1; db.execute("INSERT INTO patterns VALUES (?,?)",(k,payload)); pattern_ids[payload]=k
            for x in h:
                if len(x)<2: counts["malformed"]+=1;continue
                try: days=calendar(x[2] if len(x)>2 else "",base,end)
                except ValueError: counts["unsupportedCalendar"]+=1; continue
                if "1" not in days or not names(x): counts["noActiveDayOrNumber"]+=1;continue
                for code in names(x):
                    tag=int(len(x)>2 and bool(x[2]));notice="";effective=days
                    bulletin=bulletins.get((base.isoformat(),code))
                    if bulletin:
                        b,rule=bulletin
                        if ([c[0] for c in calls],calls[0][2],calls[-1][1])!=(rule["stops"],rule["start"],rule["end"]):
                            counts["noticeIdentityMismatch"]+=1;continue
                        # The bulletin narrows an existing row; cannot create a new operating day.
                        effective="".join(ch if (base+dt.timedelta(days=d)).isoweekday() in b["weekdays"] else "0" for d,ch in enumerate(days))
                        if "1" not in effective:continue
                        tag=1;notice=b["id"]+" "+b["url"];counts["agencyChecked"]+=1
                    items.add((code,base.isoformat(),effective,pattern_ids[payload],tag,notice))
                counts["usableSourceServices"]+=1
        db.executemany("INSERT INTO service VALUES (?,?,?,?,?,?)",sorted(items))
        report["periods"][base.isoformat()]=dict(counts,lookupRows=len(items),endsBefore=end.isoformat())
        print(base,len(items),dict(counts),flush=True)
    for manifest in sorted(cr.glob("20*/source.json")):
        m=json.loads(manifest.read_bytes()); edition=m["edition"]; sha=m["commit"]
        if m.get("repository")!="undef-i/CRTransfer" or not re.fullmatch("[0-9a-f]{40}",sha): raise ValueError("invalid CR source")
        def cr_file(name,limit):
            f=m["files"][name]
            with gzip.open(manifest.parent/(name+".gz"),"rb") as z: raw=z.read(limit+1)
            if len(raw)>limit or len(raw)!=f["bytes"] or hashlib.sha256(raw).hexdigest()!=f["sha256"] or hashlib.sha1(f"blob {len(raw)}\0".encode()+raw).hexdigest()!=f["gitBlob"]: raise ValueError("invalid CR blob")
            return json.loads(raw)
        nondaily=set(cr_file("ndt.json",100000))
        seen=set()
        for t in cr_file("rdat.json",25000000)["t"]:
            aliases=t["tn"].split("/")
            if not all(NUMBER.fullmatch(n) for n in aliases): continue
            calls=[[s["n"],s["a"],s["d"],s["km"]] for s in t["s"]]
            if not 2<=len(calls)<=250 or any(not isinstance(c[0],str) or not c[0] or not all(type(x) is int and x>=0 for x in c[1:]) for c in calls): continue
            payload=json.dumps(calls,ensure_ascii=False,separators=(",",":"))
            for code in aliases: seen.add((code,edition,sha,payload,int(t["tn"] in nondaily or code in nondaily)))
        db.executemany("INSERT INTO fare VALUES (?,?,?,?,?)",sorted(seen))
        report["fareEditions"][edition]=len(seen)
        if "rts.json" in m["files"]:
            data=cr_file("rts.json",8000000);lines={ln["i"]:ln for ln in data["l"]}; listed=set()
            for r in data["r"]:
                aliases=r["c"].split("/")
                if not all(NUMBER.fullmatch(n) for n in aliases):continue
                nodes=[]; total=0; parts=r["s"]
                for i,part in enumerate(parts):
                    ln=lines.get(part["l"]);end=parts[i+1]["n"] if i+1<len(parts) else r["e"]
                    if ln is None:break
                    vals=ln["s"];a=[j for j,v in enumerate(vals) if v["n"]==part["n"]];b=[j for j,v in enumerate(vals) if v["n"]==end]
                    if len(a)!=1 or len(b)!=1 or a==b:break
                    step=1 if b[0]>a[0] else -1
                    if not nodes:nodes.append([part["n"],0,""])
                    if nodes[-1][0]!=part["n"]:break
                    for n in range(a[0]+step,b[0]+step,step):
                        dx=abs(vals[n]["d"]-vals[n-step]["d"])
                        if vals[n]["n"]==nodes[-1][0] and dx==0:continue
                        total+=dx; nodes[-1][2]=ln["n"]; nodes.append([vals[n]["n"],total,""])
                else:
                    if 2<=len(nodes)<=2000 and 0<total<=15000:
                        # Whole unambiguous train routes only. Multiple aliases may share the public route.
                        payload=json.dumps(nodes,ensure_ascii=False,separators=(",",":"))
                        for code in aliases:listed.add((code,edition,sha,payload))
            db.executemany("INSERT INTO path_witness VALUES (?,?,?,?)",sorted(listed))
            report.setdefault("routeEditions",{})[edition]=len(listed)
    db.executescript("CREATE INDEX by_service ON service(code,base); CREATE INDEX by_fare ON fare(code,edition); CREATE INDEX by_path ON path_witness(code,edition);")
    db.commit()
    if db.execute("PRAGMA integrity_check").fetchone()!=("ok",): raise ValueError("SQLite integrity check")
    db.close();return report


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("calendars","cr","new_index","new_receipt"):p.add_argument(arg,type=Path)
    p.add_argument("--retrieved",required=True,type=dt.date.fromisoformat)
    a=p.parse_args()
    r=build(a.calendars,a.cr,a.new_index,a.retrieved.isoformat())
    with a.new_receipt.open("x") as out:json.dump(r,out,ensure_ascii=False,indent=2)
