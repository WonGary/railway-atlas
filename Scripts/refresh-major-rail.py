"""Refresh the three railway GTFS packs from local provider archives; no network.
From the developer checkout (Python >=3.9, Node >=20):
  python3 Scripts/refresh-major-rail.py --as-of 2026-12-24 --fr /path/sncf.zip --us /path/amtrak.zip --nl /path/nl.zip --out /path/new-candidate
Unspecified systems and the station indexes are carried forward. Never installs a
candidate or changes the running app. Refer to the source notices in the output.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse,subprocess,shutil,gzip,zipfile,json,datetime,sys,hashlib
root=Path(__file__).resolve().parent.parent
origin=root/'Web/station-directory/major'
def sha(p):
 h=hashlib.sha256()
 with p.open("rb") as f:
  for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
 return h.hexdigest()
def run():
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--as-of',type=datetime.date.fromisoformat,required=True)
 parser.add_argument('--out',type=Path,required=True)
 for code in ('fr','us','nl'):parser.add_argument('--'+code,type=Path)
 a=parser.parse_args();dest=a.out.resolve()
 if dest.exists() or origin in dest.parents or not dest.parent.is_dir():parser.error("choose a new staging directory under an existing parent")
 todo=[k for k in ['fr','us','nl']if getattr(a,k)]
 if not todo:parser.error("supply at least one archive")
 with TemporaryDirectory(prefix='.rail-board-',dir=dest.parent)as tmp:
  work=Path(tmp);candidate=work/'major';shutil.copytree(origin,candidate)
  evidence={'as_of':a.as_of.isoformat(),'new_inputs':{},'retained':[k for k in ['fr','us','nl','stations'] if k not in todo]}
  for code in todo:
   if code=='us' and root in dest.parents:parser.error('Stage operator downloads outside the publication tree.')
   archive=getattr(a,code).resolve()
   evidence['new_inputs'][code]=sha(archive)
   with zipfile.ZipFile(archive)as z:
    names=z.namelist()
    for k in ('agency','stops','routes','trips','stop_times','calendar','calendar_dates','licenses'):
     file=k+'.txt'
     if file not in names and k in ('calendar','calendar_dates','licenses'):continue
     if names.count(file)!=1 or z.getinfo(file).file_size>2500000000:raise ValueError('unexpected archive member '+file)
     if code=='nl':
      with z.open(file) as src:
       if k=='stop_times':
        with gzip.open(work/'nl-stop_times.gz','wb',compresslevel=1)as out:shutil.copyfileobj(src,out)
       else:
        with (work/('nl-'+k)).open('wb')as out:shutil.copyfileobj(src,out)
    if code!='nl':(work/('us3' if code=='us' else 'sncf')).symlink_to(archive)
   subprocess.run([sys.executable,'-IB',str(root/'Scripts/build-major-rail.py'),str(work),str(candidate),a.as_of.isoformat(),'363',code],check=True,cwd=root)
   prev=json.loads((origin/(code+'.json')).read_text()) if (origin/(code+'.json')).exists() else {'valid':['',''],'index':{}}
   curr=json.loads((candidate/(code+'.json')).read_text())
   date=a.as_of.strftime('%Y%m%d')
   if not curr['valid'][0]<=date<=curr['valid'][1] or curr['valid'][1]<prev['valid'][1]:raise ValueError('older or inapplicable schedule '+code)
   if not set(curr['stations'])>=set(curr['index']) or not curr['runs']:raise ValueError('invalid references')
   print(code,'station groups',len(prev['index']),'->',len(curr['index']),'expires',curr['valid'][1])
  subprocess.run([sys.executable,'-IB',str(root/'Scripts/build-major-station-index.py'),str(candidate)],check=True)
  subprocess.run(['node',str(root/'Scripts/check-major-rail.cjs'),str(candidate)],check=True,cwd=root)
  evidence['candidate']={p.name:sha(p) for p in candidate.iterdir() if p.is_file()}
  (candidate/'update-receipt.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2))
  candidate.rename(dest)
if __name__=='__main__':run()
