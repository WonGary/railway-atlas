"""Build a compact nationwide dated service-key index from pinned public timetables only."""
import argparse
import collections
import csv
import datetime as dt
import gzip
import hashlib
import importlib.util
import io
import json
import re
import sqlite3
from pathlib import Path

spec=importlib.util.spec_from_file_location("calendar_builder",Path(__file__).with_name("build-passport-calendar.py"))
cal=importlib.util.module_from_spec(spec);spec.loader.exec_module(cal)
def compact(v):return json.dumps(v,ensure_ascii=False,separators=(",",":"))
def digest(data):return hashlib.sha256(data).hexdigest()
def text(v):return isinstance(v,str) and 0<len(v)<=80 and all(ord(c)>=32 for c in v)
def distance_marks(stops, via):
    pos=collections.defaultdict(list)
    for i,(n,_,_) in enumerate(via):pos[n].append(i)
    selected=[pos[s] for s in stops]
    if any(len(v)!=1 for v in selected):return None
    ii=[v[0] for v in selected]
    if ii[0]!=0 or ii[-1]!=len(via)-1 or any(a>=b for a,b in zip(ii,ii[1:])):return None
    return [via[i][1] for i in ii]
def topology(data):
    lines={r["i"]:r for r in data["l"]}
    if len(lines)!=len(data["l"]):raise ValueError("duplicate line")
    by=collections.defaultdict(set)
    for r in data["r"]:
        parts=r["s"];nodes=[];km=0
        if not 0<len(parts)<=1000:continue
        for i,part in enumerate(parts):
            end=parts[i+1]["n"] if i+1<len(parts) else r["e"];line=lines.get(part["l"])
            if not line or not text(line["n"]):break
            ss=line["s"];ns=[x["n"] for x in ss]
            if ns.count(part["n"])!=1 or ns.count(end)!=1:break
            a,b=ns.index(part["n"]),ns.index(end)
            if a==b:break
            step=1 if a<b else -1
            for j in range(a,b,step):
                u,v=ss[j],ss[j+step];delta=abs(u["d"]-v["d"])
                if u["n"]==v["n"] and delta==0:continue
                nodes.append((u["n"],km,line["n"]));km+=delta
        else:
            nodes.append((r["e"],km,""))
            if 2<=len(nodes)<=2000 and 0<km<=15000 and all(text(n) for n,_,_ in nodes):
                for code in r["c"].split("/"):
                    if cal.NUMBER.fullmatch(code):by[code].add(tuple(nodes))
                continue
        # A malformed route with the same endpoints could conceal a conflicting alternative.
        if parts:
            for code in r["c"].split("/"):
                by[code].add(((parts[0]["n"],-1,""),(r["e"],-1,"")))
    return by
def verified(folder,m,name,limit):
    obj=m["files"][name]; size=obj["bytes"]
    if not 0<size<=limit:raise ValueError("snapshot file size")
    with gzip.open(folder/(name+".gz"),"rb") as f:raw=f.read(size+1)
    if len(raw)!=size or digest(raw)!=obj["sha256"] or hashlib.sha1(f"blob {size}\0".encode()+raw).hexdigest()!=obj["gitBlob"]:
        raise ValueError("snapshot hash mismatch")
    return raw
def build(source,folders,out):
    # Only commits listed in the reviewed manifest are admitted.
    pinned=json.loads(Path(__file__).with_name("passport-route-editions.json").read_bytes())
    manifests={}
    for folder in folders:
        for p in folder.glob("20*/source.json"):
            m=json.loads(p.read_bytes());key=m["commit"]
            if key not in pinned:continue
            if (m["repository"]!="undef-i/CRTransfer" or m["edition"]!=pinned[key] or key in manifests
                or verified(p.parent,m,"version",32).decode().strip()!=m["edition"].replace("-","")):raise ValueError("snapshot provenance")
            manifests[key]=(p.parent,m)
    if set(manifests)!=set(pinned):raise ValueError("missing pinned snapshots")
    with out.open("xb"):pass
    db=sqlite3.connect(out)
    db.executescript("""
        PRAGMA application_id=1380012875; PRAGMA user_version=1;
        CREATE TABLE profile(id INTEGER PRIMARY KEY,calls TEXT NOT NULL);
        CREATE TABLE marks(id INTEGER PRIMARY KEY,km TEXT NOT NULL);
        CREATE TABLE run(code TEXT,base TEXT,days TEXT,explicit INTEGER,profile INTEGER,service_key TEXT);
        CREATE TABLE witness(code TEXT,edition TEXT,commit_id TEXT,profile INTEGER,marks INTEGER,via TEXT,nondaily INTEGER);
    """)
    profiles={};marks={}
    def intern(table,dic,vals):
        payload=compact(vals)
        if payload not in dic:
            dic[payload]=len(dic)+1
            db.execute(f"INSERT INTO {table} VALUES(?,?)",(dic[payload],payload))
        return dic[payload]
    def sig(via):return digest("\n".join(f"{n}\t{k}\t{ln}" for n,k,ln in via).encode())
    for commit,(folder,m) in sorted(manifests.items(),key=lambda x:(x[1][1]["edition"],x[0])):
        def read(n,lim):return json.loads(verified(folder,m,n+".json",lim))
        via=topology(read("rts",9_000_000)) if "rts.json" in m["files"] else {}
        nd=set(read("ndt",100_000));insert=set(); hashes={}
        for t in read("rdat",31_000_000)["t"]:
            s=t["s"];aliases=t["tn"].split("/")
            if not 2<=len(s)<=250 or not all(cal.NUMBER.fullmatch(x) for x in aliases):continue
            if not all(text(p["n"]) and all(type(p[k]) is int and 0<=p[k]<=22000 for k in ("a","d","km")) for p in s):continue
            names=[p["n"] for p in s]; km=[p["km"]-s[0]["km"] for p in s]
            if any(a>=b for a,b in zip(km,km[1:])):continue
            calls=[[p["n"],p["a"] if i else None,p["d"] if i<len(s)-1 else None] for i,p in enumerate(s)]
            if any(calls[i][2]>calls[i+1][1] for i in range(len(s)-1)):continue
            profile=intern("profile",profiles,calls); marksid=intern("marks",marks,km)
            for code in aliases:
                paths=set()
                for v in via.get(code,()):
                    if v[0][0]!=names[0] or v[-1][0]!=names[-1]:continue
                    if v[0][1]<0:paths.add("!");continue
                    pos=distance_marks(names,v)
                    if pos is None or any(abs(a-b)>1 for a,b in zip(pos,km)):continue
                    if v not in hashes:hashes[v]=sig(v)
                    paths.add(hashes[v])
                proof="!" if len(paths)>1 else next(iter(paths),"")
                insert.add((code,m["edition"],commit,profile,marksid,proof,int(t["tn"] in nd or code in nd)))
        db.executemany("INSERT INTO witness VALUES(?,?,?,?,?,?,?)",sorted(insert))
        print(m["edition"],commit[:12],len(insert),flush=True)
    stations=collections.defaultdict(set)
    for r in csv.reader(io.StringIO(cal.read(source,"station.min.csv"))):
        if len(r)>=2:stations[r[1]].add(r[0])
    stations={k:next(iter(v)) for k,v in stations.items() if len(v)==1}
    notices=json.loads(Path(__file__).with_name("calendar-bulletins.json").read_bytes())
    agency={(b["period"],code):(b,rule) for b in notices for code,rule in b["services"].items()}
    for i,period in enumerate(cal.PERIODS[:-1]):
        base,end=map(cal.calday,cal.PERIODS[i:i+2]);insert=set()
        for block in cal.read(source,f"cr{period}.min.csv").replace("\r\n","\n").strip().split("\n\n"):
            rows=list(csv.reader(io.StringIO(block)));hs=[r for r in rows if r and re.fullmatch("[A-Za-z0-9]{12}",r[0])]
            try:calls=cal.timetable([r for r in rows if r and r not in hs],stations)
            except ValueError:continue
            # Retain unmatched active patterns as well: a second valid key or schedule must veto a guess.
            prof=intern("profile",profiles,calls)
            for h in hs:
                if len(h)<2:continue
                try:mask=cal.calendar(h[2] if len(h)>2 else "",base,end)
                except ValueError:continue
                for code in cal.names(h):
                    days=mask;explicit=int(len(h)>2 and bool(h[2]))
                    if (entry:=agency.get((base.isoformat(),code))):
                        b,rule=entry
                        if ([c[0] for c in calls],calls[0][2],calls[-1][1])!=(rule["stops"],rule["start"],rule["end"]):continue
                        days="".join(bit if (base+dt.timedelta(days=d)).isoweekday() in b["weekdays"] else "0" for d,bit in enumerate(days));explicit=1
                    if "1" in days:insert.add((code,base.isoformat(),days,explicit,prof,h[0]))
        db.executemany("INSERT INTO run VALUES(?,?,?,?,?,?)",sorted(insert))
    db.executescript("CREATE INDEX by_code ON run(code,base); CREATE INDEX by_profile ON witness(profile,code,edition);")
    db.commit()
    if db.execute("PRAGMA integrity_check").fetchone()!=("ok",):raise ValueError("integrity")
    print({t:db.execute(f"SELECT count(*) FROM {t}").fetchone()[0] for t in ("profile","marks","run","witness")})
    db.close()
if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("calendars",type=Path);p.add_argument("output",type=Path);p.add_argument("editions",nargs="+",type=Path)
    a=p.parse_args();build(a.calendars,a.editions,a.output)
