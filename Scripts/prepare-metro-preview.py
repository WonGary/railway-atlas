"""Build a separate review feed from a combined Overpass snapshot. No publishing."""
import hashlib,json,runpy,subprocess,sys,tempfile
from pathlib import Path
from collections import defaultdict

root=Path(__file__).resolve().parents[1]
scripts=root/'Scripts'
snapshot,check,destination=map(lambda arg:Path(arg).resolve(),sys.argv[1:])
old=root/'Web/data/metro-updates'
if destination.exists():
    raise SystemExit("Choose an unused preview directory")
def read(p):
    return json.loads(p.read_bytes())
def run(*args):
    subprocess.run([str(a) for a in args],check=True)
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    runpy.run_path(str(scripts/'metro-lifecycle.py'))['audit'](snapshot,old/'manifest.json',work)
    previous=read(old/'manifest.json')
    convert=(scripts/'build-national-metro.mjs').as_uri()
    bridge="""
    import fs from 'node:fs';
    const [mod,raw,archive,geo]=process.argv.slice(1),{convert}=await import(mod);
    const rows=JSON.parse(fs.readFileSync(archive)).records;
    function reference(key){return {type:"FeatureCollection",features:rows.filter(r=>r.route.tags["atlas:citySource"]?.startsWith(key+":"))
    .map(r=>({properties:{city:r.city,osm_id:r.route.tags.osm_id,network:r.route.tags.network}}))}}
    const {document}=convert(JSON.parse(fs.readFileSync(raw)),reference("github-reference"),reference("taiwan-reference"));
    document.features=document.features.filter(f=>f.geometry);
    fs.writeFileSync(geo,JSON.stringify(document));
    """
    run('node','--input-type=module','-e',bridge,convert,work/'filtered.json',root/'Web/data/china-metro-overview.json',work/'routes.geojson')
    date=read(work/'audit.json')['stamp'][:10]
    run(check,'--build-national-overview',work/'routes.geojson',work/'snapshot.json',date)
    data=read(work/'snapshot.json')
    cities=defaultdict(list)
    for row in data['records']:cities[row['city']].append(row)
    held=[]
    for chunk in previous['chunks']:
        name=chunk['city']
        if len(cities[name])*5<chunk['count']*4:
            source=old/(chunk['hash']+'.json')
            if hashlib.sha256(source.read_bytes()).hexdigest()!=chunk['hash']:raise ValueError(name)
            cities[name]=read(source)
            held.append(name)
    data['records']=[r for rows in cities.values() for r in rows]
    if len({r['route']['id'] for r in data['records']})!=len(data['records']):raise ValueError('Duplicate relation')
    (work/'snapshot.json').write_text(json.dumps(data,ensure_ascii=False,separators=(',',':')))
    run('node',scripts/'build-metro-feed.mjs',work/'snapshot.json',destination)
    (destination/'audit.json').write_bytes((work/'audit.json').read_bytes())
    (destination/'review.json').write_text(json.dumps(dict(held=held,previous=previous['sourceDate'],candidate=date),ensure_ascii=False,indent=2))
    print('For review only. Held at previous date:',held)
