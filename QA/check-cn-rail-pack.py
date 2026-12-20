"""Offline acceptance of the distributable data, independent of the generator."""
import collections, hashlib, json, pathlib, re, sys
web=pathlib.Path(sys.argv[1]) if len(sys.argv)>1 else pathlib.Path(__file__).resolve().parents[1]/"Web"
base=web/"station-directory/rail-offline"
def load(p):return json.loads(p.read_bytes())
c,m=load(base/"catalog.json"),load(base/"packs.json")
assert c["version"]==m["version"] and m["license"]=="ODbL-1.0"
assert m["revision"] >= 1 and set(m["baseFiles"]) == {"catalog.json","pins.json","coarse.json",*(f"shape-{i:02}.json" for i in range(16))}
for name,meta in m["baseFiles"].items():
    raw=(base/name).read_bytes()
    assert len(raw)==meta["bytes"] and hashlib.sha256(raw).hexdigest()==meta["sha256"]
refs={r[0]:r for r in c["lines"]};assert len(refs)==len(c["lines"])
buckets=[load(base/f"shape-{n:02}.json") for n in range(c["buckets"])]
assert set(refs)=={k for t in buckets for k in t}
pins={p[0]:p for p in load(base/"pins.json")}
def record(name):
    r=refs[name];return buckets[r[3]][name]
gan=record("甘泉线")
# Independently fixed from OSM relation 7951311; the terminal is the station,
# not the identically named town, international border, or a way endpoint.
assert [(s[0],s[1]) for s in (gan["stops"][0],gan["stops"][-2],gan["stops"][-1])]==[
    (4071020923,"万水泉南二场"),(4072951316,"特默特"),(4072951317,"甘其毛都")]
assert gan["relations"]==[7951311] and gan["order"]=="relation-order" and len(gan["stops"])==19
assert [s[0] for s in gan["connections"]]==[4071020924]
assert abs(pins[4072951317][2]-42.374142)<.00001 and abs(pins[4072951317][3]-107.609638)<.00001
assert "甘泉线" not in c["stations"].get("甘泉",[]) and "甘泉线" not in c["stations"].get("甘泉北",[])
assert c["aliases"]["甘泉铁路"]=="甘泉线"
for name,row in refs.items():
    rec=record(name);assert rec["parts"] and len(rec["stops"])==row[5]
    for s in rec["stops"]+rec["connections"]:
        assert name in pins[s[0]][5] and pins[s[0]][1:5]==s[1:5] and name in c["stations"][s[1]]
old={};counts=collections.Counter();ids=set();gn=set()
for key,e in m["cells"].items():
    assert re.fullmatch(r"data/rail/(detail|offline-detail)/\d+-\d+-[a-f\d]+\.json",e["path"])
    b=(web/e["path"]).read_bytes();assert len(b)==e["bytes"] and hashlib.sha256(b).hexdigest()==e["sha256"]
    for row in json.loads(b):
        assert row[3] not in {"military","subway","tram","light_rail","monorail"}
        ids.add(row[0])
        if row[1]=="甘泉线":gn.add(row[0])
    counts[e["region"]]+=len(b)
assert set(counts)==set(m["regions"]) and len(gn)==300 and len(ids)>390000
assert c["aliases"]["京沪高速线"]=="京沪高铁" and 356778 in record("京沪高铁")["relations"]
assert refs["京沪高铁"][4][0]<32 and refs["京沪高铁"][4][2]>39
assert "丹昆特大桥" not in refs
assert "兰新线" in pins[9524436514][5] and "兰新线" in c["stations"]["石坂墩"]
assert any(s[0]==9524436514 for s in record("兰新线")["stops"])
for name,kind in [("甘泉线","货运及工业铁路"),("京沪高铁","高速铁路"),("柳沟南联络线","联络线"),("青藏线","其他铁路"),("集通线","其他铁路")]:
    assert refs[name][2]==kind and record(name)["parts"]
print(json.dumps(dict(version=c["version"],entries=len(refs),withStops=sum(r[5]>0 for r in refs.values()),
    nodes=len(pins),cells=len(m["cells"]),regions=len(counts),ways=len(ids),bytes=sum(counts.values()),
    ganStations=len(gan["stops"]),ganConnections=len(gan["connections"]),examples=["甘泉线","京沪高速线","柳沟南联络线","青藏线","集通线"]),ensure_ascii=False))
