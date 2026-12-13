"""Build the public schedule archive, without a passport or a live API.

Input directories are explicit: never discover personal/application databases.
Pack only licensed timetable projections. For other sources keep edition citations only.
"""
import argparse
import csv
import datetime as dt
import hashlib
import io
import json
import re
import sqlite3
import zipfile
from collections import Counter
from pathlib import Path


def load(p):
    return json.loads(p.read_bytes())


def write(p, obj):
    p.write_text(json.dumps(obj, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n")


def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20), b""):
            h.update(chunk)
    return h.hexdigest()


CODE = re.compile(r"[A-Z]{0,3}\d{1,6}[A-Z]?")
WIKI = "https://zh.wikipedia.org/w/index.php?oldid="
RR = "https://api.raillog.top/api/train-timetables/versions"
SPLIT = re.compile(r"(?m)^==\s*[时時]刻表\s*==\s*$")
METRO_ID = "metroman-20160310"
METRO_ORIGIN = "https://github.com/metromancn/Parse12306/blob/6fc9f94512b80238bb862b6825e15470bf83e40b/"
METRO_EDITION = dict(id=METRO_ID, day="2016-03-10", provider="吴秋平 / MetroMan",
    mode="dated-workbook", url=METRO_ORIGIN+"output/全国高速列车时刻表_20160310.xlsx",
    rights="MIT", title="2016 年全国高速列车时刻表（高铁、动车、城际）",
    sha256="ee931e4296a33a8f1154dbccac9e0e427f216db5559e547dcad2fe3d60903364", bytes=3085085)


def train_table(raw):
    """Read only the first literal, two-direction station table of the timetable section.

    Refuse unrecognised headers, merged rows, templates and mismatched directions.
    Oldid is an edition of the article, NOT an effective date of a service.
    """
    section = SPLIT.split(raw, maxsplit=1)
    if len(section) != 2:
        return []
    text = re.split(r"(?m)^==[^=].*?[^=]==\s*$", section[1], maxsplit=1)[0]
    table = re.search(r"(?ms)^\{\|[^\n]*wikitable[^\n]*\n(.*?)^\|\}", text)
    if not table:
        return []
    prefix = text[:table.start()]
    if re.search(r"(?i)歷史時刻|历史时刻|取消前|废止前|廢止前", prefix):
        return []
    # Primary labels are from this table, not the current title of the redirect.
    rows = re.split(r"(?m)^\|-\s*$", table[1])
    codes = re.findall(r"(?m)^!\s*colspan\s*=\s*[\"']?[24][\"']?\s*\|\s*([A-Z]\d{1,5})次", rows[0])
    if len(codes) != 2 or len(rows) < 4 or not re.search("停靠站|車站|车站", rows[0]):
        return []
    header = re.sub(r"\s+", "", rows[1]).replace("點", "点").replace("開", "开")
    if not re.search(r"到点[|!]{2}开点[|!]{2}到点[|!]{2}开点", header):
        return []
    effective = re.search(r"(?:截至|截止|資料更新至|资料更新至)\s*(\d{4})年(\d{1,2})月(\d{1,2})日", prefix)
    effective = dt.date(*map(int, effective.groups())).isoformat() if effective else None
    items = [[], []]
    for row in rows[2:]:
        cols = row.strip().removeprefix("|").split("||")
        if len(cols) not in (5, 9):
            return []
        mid = len(cols) // 2
        station = cols[mid].strip()
        link = re.match(r"\[\[([^|\]]+)(?:\|([^]\n]+))?]]", station)
        tpl = re.match(r"\{\{(?:车站|車站|站|stn)\|([^}|]+)}}", station, re.I)
        if not link and not tpl:
            return []
        name = (link[2] or link[1]).strip() if link else tpl[1].strip()
        if not name or len(name) > 40:
            return []
        if any(s in station for s in ("不办理客运", "不辦理客運", "技術停車", "技术停车")):
            continue
        for i, (arr, dep) in enumerate((cols[mid-2:mid], cols[mid+1:mid+3])):
            times = []
            for cell in (arr, dep):
                cell = cell.strip().replace("：", ":")
                if re.fullmatch(r"[—–\-－…/↓↑丨|]+|", cell):
                    times.append(None)
                elif re.fullmatch(r"(?:[01]?\d|2[0-3]):[0-5]\d", cell):
                    times.append(cell.zfill(5))
                else:
                    return []
            if any(times):
                items[i].append([name, *times])
    items[1].reverse()
    result = []
    for code, calls in zip(codes, items):
        if not 2 <= len(calls) <= 180 or calls[0][1] or not calls[0][2] or not calls[-1][1] or calls[-1][2]:
            continue
        prev = -1
        day = 0
        for call in calls:
            for k in (1, 2):
                t = call[k]
                if t is None:
                    continue
                minute = int(t[:2])*60 + int(t[3:])
                if minute + day*1440 < prev:
                    day += 1
                prev = minute + day*1440
                call[k] = prev
        if day <= 8:
            result.append((code, effective, calls))
    return result


def freeze(a):
    citations, samples, found = [], [], set()
    versions = sorted(set(load(a.versions)))
    assert all(dt.date.fromisoformat(d.replace(".", "-")) for d in versions)
    for v in versions:
        day = v.replace(".", "-")
        if "2010-01-01" <= day <= a.through:
            citations.append(dict(id="rr-"+v, day=day, provider="RailLog", mode="link", url=RR, rights="upstream-only"))
    for entry in load(a.releases):
        asset = entry.get("asset") or {}
        if not re.fullmatch(r"sha256:[a-f0-9]{64}", asset.get("sha") or "") or not asset.get("bytes"):
            continue
        if not re.fullmatch(r"gtfs-\d{8}-\d{6}", entry["tag"]) or entry["day"] > a.through:
            continue
        assert asset["url"] == f'https://github.com/wensimehrp/chinese-railway-gtfs/releases/download/{entry["tag"]}/output_gtfs.zip'
        citations.append(dict(id=entry["tag"], day=entry["day"], provider="China Railway GTFS", mode="upstream-feed",
                              url=asset["url"], rights="CC-BY-4.0", sha256=asset["sha"][7:], bytes=asset["bytes"]))
    for f in sorted(a.wiki.glob("*.json")):
        src = load(f)
        rid = src.get("id")
        if type(rid) != int or rid <= 0 or rid in found:
            continue
        day = src["timestamp"][:10]
        if not "2010-01-01" <= day <= a.through:
            continue
        found.add(rid)
        trains = train_table(src.get("text", ""))
        if not trains:
            continue
        identifier = f"zhwiki-{rid}"
        citations.append(dict(id=identifier, day=day, provider="中文维基百科贡献者", mode="revision-sample",
                              url=WIKI+str(rid), rights="CC-BY-SA-4.0", title=src["page"]))
        for code, effective, stops in trains:
            samples.append(dict(source=identifier, code=code, day=day, tableAsOf=effective, stops=stops))
    write(a.out/"editions.json", sorted(citations, key=lambda r:(r["day"],r["id"])))
    write(a.out/"reference-calls.json", sorted(samples, key=lambda r:(r["code"],r["day"],r["source"])))


DDL = """
PRAGMA user_version=1;
PRAGMA application_id=1380010056;
PRAGMA foreign_keys=ON;
CREATE TABLE edition(id TEXT PRIMARY KEY,day TEXT NOT NULL,provider TEXT NOT NULL,mode TEXT NOT NULL,
 url TEXT NOT NULL,rights TEXT NOT NULL,title TEXT,sha256 TEXT,bytes INTEGER) WITHOUT ROWID;
CREATE TABLE service(id INTEGER PRIMARY KEY,edition_id TEXT NOT NULL REFERENCES edition(id),
 code TEXT NOT NULL,variant TEXT NOT NULL,table_as_of TEXT,calendar_id TEXT,
 UNIQUE(edition_id,code,variant));
CREATE INDEX by_code ON service(code,edition_id);
CREATE TABLE stop(service_id INTEGER NOT NULL REFERENCES service(id),seq INTEGER NOT NULL,station TEXT NOT NULL,
 arrival_min INTEGER,departure_min INTEGER,PRIMARY KEY(service_id,seq)) WITHOUT ROWID;
CREATE TABLE service_day(edition_id TEXT NOT NULL REFERENCES edition(id),calendar_id TEXT NOT NULL,
 day TEXT NOT NULL,PRIMARY KEY(edition_id,calendar_id,day)) WITHOUT ROWID;
"""


def gtfs(con, zip_path, item):
    assert sha(zip_path) == item["sha256"] and zip_path.stat().st_size == item["bytes"], "GTFS checksum mismatch"
    with zipfile.ZipFile(zip_path) as z:
        def data(name):
            with z.open(name) as f:
                yield from csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig", newline=""))
        def norm(day):
            return dt.datetime.strptime(day, "%Y%m%d").date().isoformat()
        def minute(t):
            if not t:
                return None
            h,m,s = map(int, t.split(":"))
            if not 0<=h<240 or not 0<=m<60 or s!=0:
                raise ValueError("unsupported time: "+t)
            return h*60+m
        stations = {r["stop_id"]:r["stop_name"] for r in data("stops.txt")}
        routes = {r["route_id"]:r.get("route_short_name","") for r in data("routes.txt")}
        calendar = set()
        if "calendar.txt" in z.namelist():
            for r in data("calendar.txt"):
                start,end = (dt.date.fromisoformat(norm(r[k])) for k in ("start_date","end_date"))
                if not 0 <= (end-start).days <= 730:
                    raise ValueError("calendar span")
                for d in range((end-start).days+1):
                    day=start+dt.timedelta(days=d)
                    if r[("monday","tuesday","wednesday","thursday","friday","saturday","sunday")[day.weekday()]]=="1":
                        calendar.add((r["service_id"],day.isoformat()))
        if "calendar_dates.txt" in z.namelist():
            for r in data("calendar_dates.txt"):
                key = (r["service_id"], norm(r["date"]))
                if r["exception_type"]=="1":
                    calendar.add(key)
                elif r["exception_type"]=="2":
                    calendar.discard(key)
                else:
                    raise ValueError("unexpected exception")
        con.executemany("INSERT INTO service_day VALUES(?,?,?)", ((item["id"],k,v) for k,v in sorted(calendar)))
        trips = {}
        for r in data("trips.txt"):
            code = r.get("trip_short_name","") or routes.get(r["route_id"],"")
            if not CODE.fullmatch(code):
                continue
            cur=con.execute("INSERT INTO service(edition_id,code,variant,calendar_id) VALUES(?,?,?,?)",
                            (item["id"],code,r["trip_id"],r["service_id"]))
            trips[r["trip_id"]]=cur.lastrowid
        for r in data("stop_times.txt"):
            if r["trip_id"] in trips:
                con.execute("INSERT INTO stop VALUES(?,?,?,?,?)",
                            (trips[r["trip_id"]],int(r["stop_sequence"]),stations[r["stop_id"]],
                             minute(r["arrival_time"]),minute(r["departure_time"])))
        if len(trips)<500:
            raise ValueError("not a national passenger feed; check number field")

def metroman(con, path):
    """Read the published workbook only. ALL is an undated snapshot; no fabricated calendar."""
    import openpyxl
    from openpyxl.utils.datetime import from_excel
    item=METRO_EDITION
    if path.stat().st_size!=item["bytes"] or sha(path)!=item["sha256"]:
        raise ValueError("unexpected MetroMan source bytes")
    w=openpyxl.load_workbook(path,read_only=True,data_only=True)
    try:
        date=w["简介"]["B6"].value
        if not isinstance(date,(dt.date,dt.datetime)): date=from_excel(date,w.epoch)
        assert date.strftime("%Y-%m-%d")==item["day"]
        rows=iter(w["时刻表"].values)
        assert tuple(next(rows))==("车次","起点","终点","出发时间","到达时间","类别","服务","站序","站名","到站时间","出发时间","停留时间","是否开通","运行日期","其他")
        days_seen=set(); skipped=Counter(); counts=Counter()
        def minute(t):
            if t is None or t=="----":return None
            if not isinstance(t,dt.time) or t.second or t.microsecond:raise ValueError("unsupported time cell")
            return 60*t.hour+t.minute
        def save(raw,row_number):
            if not raw:return
            counts["inputVariants"]+=1
            a=raw[0]
            codes=a[0].split("/")
            if not all(CODE.fullmatch(c) for c in codes):skipped["unrecognised train identifier"]+=1;return
            if any(s[12] is not True for s in raw):
                skipped["contains station marked not open"]+=1;return
            if a[1]!=a[8] or a[2]!=raw[-1][8]:
                skipped["endpoints disagree with header"]+=1;return
            seq=[r[7] for r in raw]
            if len(raw)<2 or seq[0]!=1 or any(not isinstance(v,int) for v in seq) or any(y<=x for x,y in zip(seq,seq[1:])):
                skipped["ambiguous station order"]+=1;return
            calls=[]; prev=-1;offset=0
            if minute(a[3])!=minute(a[10]) or minute(a[4])!=minute(raw[-1][9]):
                skipped["terminal time disagrees with header"]+=1;return
            for i,r in enumerate(raw):
                pair=[None if i==0 else minute(r[9]),None if i==len(raw)-1 else minute(r[10])]
                if pair==[None,None] or not isinstance(r[8],str) or not r[8].strip():
                    skipped["missing call"]+=1;return
                for k,t in enumerate(pair):
                    if t is None:continue
                    if t+offset<prev:offset+=1440
                    pair[k]=prev=t+offset
                calls.append((r[7],r[8],*pair))
            if offset>2*1440:
                skipped["ambiguous day offset"]+=1;return
            cal=None
            if a[13]!="ALL":
                cell=a[13]
                values=[cell.strftime("%Y-%m-%d")] if isinstance(cell,dt.date) else sorted(set(cell.split("|")))
                if not values or any(dt.date.fromisoformat(d).year!=2016 for d in values):raise ValueError("invalid date list")
                cal="days-"+hashlib.sha256("|".join(values).encode()).hexdigest()[:24]
                if cal not in days_seen:
                    con.executemany("INSERT INTO service_day VALUES(?,?,?)",((METRO_ID,cal,s) for s in values))
                    days_seen.add(cal)
            counts["explicitDateVariants" if cal else "snapshotOnlyVariants"]+=1
            for code in dict.fromkeys(codes):
                key=con.execute("INSERT INTO service(edition_id,code,variant,table_as_of,calendar_id) VALUES(?,?,?,?,?)",
                    (METRO_ID,code,"sheet-row-"+str(row_number),None if cal else item["day"],cal)).lastrowid
                con.executemany("INSERT INTO stop VALUES(?,?,?,?,?)",((key,*s) for s in calls))
        chunk=[];start=2
        for i,r in enumerate(rows,2):
            if r[0]:
                save(chunk,start);chunk=[];start=i
            chunk.append(r)
        save(chunk,start)
        assert counts["inputVariants"]==4458 and sum(skipped.values())+counts["explicitDateVariants"]+counts["snapshotOnlyVariants"]==4458
        return dict(counts=counts,skipped=skipped)
    finally:w.close()


def build(a):
    editions=load(a.out/"editions.json")
    if a.metroman:
        editions=[e for e in editions if e["id"]!=METRO_ID]+[METRO_EDITION]
        editions.sort(key=lambda e:(e["day"],e["id"]))
    elif any(e["id"]==METRO_ID for e in editions):
        raise ValueError("supply the MetroMan workbook to rebuild this edition")
    rows=load(a.out/"reference-calls.json")
    dest=a.out/"train-history.sqlite"
    tmp=dest.with_suffix(".building")
    if tmp.exists():
        raise ValueError("unfinished build exists: "+str(tmp))
    con=sqlite3.connect(tmp)
    try:
        con.executescript(DDL)
        for e in editions:
            con.execute("INSERT INTO edition VALUES(?,?,?,?,?,?,?,?,?)",tuple(e.get(k) for k in ("id","day","provider","mode","url","rights","title","sha256","bytes")))
        for r in rows:
            key=con.execute("INSERT INTO service(edition_id,code,variant,table_as_of) VALUES(?,?,?,?)",
                            (r["source"],r["code"],r["code"],r["tableAsOf"])).lastrowid
            con.executemany("INSERT INTO stop VALUES(?,?,?,?,?)",((key,i,*s) for i,s in enumerate(r["stops"],1)))
        for tag,p in a.feed:
            item=next(e for e in editions if e["id"]==tag and e["rights"]=="CC-BY-4.0")
            gtfs(con,Path(p),item)
        if a.metroman: sheet_stats=metroman(con,a.metroman)
        con.commit()
        assert not con.execute("PRAGMA foreign_key_check").fetchall()
        assert con.execute("PRAGMA integrity_check").fetchone()==("ok",)
        assert not con.execute("SELECT 1 FROM service s WHERE (SELECT count(*) FROM stop WHERE service_id=s.id)<2 LIMIT 1").fetchall()
        con.execute("VACUUM")
        totals={t:con.execute("select count(*) from "+t).fetchone()[0] for t in ("edition","service","stop","service_day")}
        counts=con.execute("""SELECT e.id,count(DISTINCT s.code),count(DISTINCT s.id),count(*) FROM edition e JOIN service s ON s.edition_id=e.id JOIN stop p ON p.service_id=s.id GROUP BY e.id ORDER BY e.day,e.id""").fetchall()
        buckets=[{} for _ in range(32)]
        calendar={}
        for eid,cal,d in con.execute("SELECT edition_id,calendar_id,day FROM service_day ORDER BY 1,2,3"):
            calendar.setdefault(eid+":"+cal,[]).append(d)
        for sid,eid,code,variant,table_day,cal in con.execute("SELECT id,edition_id,code,variant,table_as_of,calendar_id FROM service ORDER BY code,edition_id,variant"):
            calls=con.execute("SELECT station,arrival_min,departure_min FROM stop WHERE service_id=? ORDER BY seq",(sid,)).fetchall()
            bucket=sum(code.encode("ascii"))%len(buckets)
            buckets[bucket].setdefault(code,[]).append([eid,variant,table_day,cal,calls])
        web=a.out/"by-code"; web.mkdir(exist_ok=True)
        for i,data in enumerate(buckets):
            write(web/f"{i:02d}.json",data)
        write(a.out/"calendars.json",calendar)
    except BaseException:
        con.close()
        tmp.unlink(missing_ok=True)
        raise
    con.close()
    tmp.replace(dest)
    if a.metroman:
        write(a.out/"editions.json",editions)
        write(a.out/"metroman-import.json",dict(source=METRO_ID,**sheet_stats))
    write(a.out/"manifest.json",dict(schema=1,database=dest.name,bytes=dest.stat().st_size,sha256=sha(dest),
          totals=totals,packed=[dict(id=i,codes=n,variants=v,stops=k) for i,n,v,k in counts]))


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out",type=Path,required=True)
    sub=ap.add_subparsers(dest="command",required=True)
    f=sub.add_parser("freeze")
    for k in ("wiki","versions","releases"):
        f.add_argument("--"+k,required=True,type=Path)
    f.add_argument("--through",required=True)
    b=sub.add_parser("build");b.add_argument("--feed",nargs=2,action="append",default=[],metavar=("TAG","ZIP"))
    b.add_argument("--metroman",type=Path,help="original 2016-03-10 MetroMan .xlsx (openpyxl needed only to rebuild)")
    a=ap.parse_args();a.out.mkdir(parents=True, exist_ok=True)
    (freeze if a.command=="freeze" else build)(a)
