from pathlib import Path
import json,unicodedata,re,collections
def build_index(folder):
 def norm(s):return ''.join(c for c in unicodedata.normalize('NFKD',s.lower()) if c.isalnum())
 db=json.loads((folder/'stations.json').read_text())
 result=[]
 aliases={'8011160':'柏林中央站 Berlin Hbf','8000261':'慕尼黑中央站 Munich','8002549':'汉堡中央站','8000105':'法兰克福中央站','8000207':'科隆中央站','KGX':'伦敦国王十字站','WAT':'伦敦滑铁卢站','MAN':'曼彻斯特皮卡迪利站','PAD':'伦敦帕丁顿站','EDB':'爱丁堡','EUS':'伦敦尤斯顿','NYP':'纽约宾州站 New York Penn Station','WAS':'华盛顿联合车站','LAX':'洛杉矶联合车站 Los Angeles Union Station','CHI':'芝加哥联合车站','BOS':'波士顿南站 South Station','SEA':'西雅图 King Street','PHL':'费城','StopArea:OCE87686006':'巴黎里昂站 Gare de Lyon','StopArea:OCE87271007':'巴黎北站','StopArea:OCE87391003':'巴黎蒙帕纳斯站','StopArea:OCE87113001':'巴黎东站','StopArea:OCE87723197':'里昂帕尔迪厄','stoparea:18188':'阿姆斯特丹中央站','1039':'东京站 Tokyo','0866':'新宿 Shinjuku','0913':'仙台 Sendai','0204':'上野 Ueno','0788':'品川 Shinagawa','0350':'大宫 Omiya','15':'新大阪 Shin Osaka','13':'京都 Kyoto','10':'名古屋 Nagoya','3':'新横滨 Shin Yokohama'}
 for system,display in [('de','DBF'),('gb','National Rail'),('fr','SNCF'),('nl','OVapi'),('us','Amtrak'),('jr','JR 东日本'),('tokaido','JR 东海')]:
  if system=='us' and not (folder/'us.json').exists():
   # Public starter entries are linked to OSM points, not a copy of a carrier feed.
   osm=json.loads((Path(__file__).resolve().parent.parent/'Web/station-directory/world-stations.json').read_text())
   ids={895371274:'NYP',6097540128:'WAS',268547062:'LAX',5073776567:'CHI',6097540130:'BAL',2051677435:'NWK'}
   items=[[name,y/1e7,x/1e7,ids[ref]] for name,_,y,x,ref in osm if ref in ids]
   # OSM way/29742438 (Amtrak), QLever centroid checked 2026-12-24.
   # The similarly named node/1216900828 is in Michigan.
   items.append(["South Station",42.3507011,-71.0555590,"BOS"])
  elif system in db:items=db[system]
  else:items=[[n,y,x,code] for code,(n,y,x,zone,_) in json.loads((folder/(system+'.json')).read_text())['stations'].items()]
  for name,lat,lon,code,*rest in items:
   if not name or not -85<=lat<=85 or not -180<=lon<=180:continue
   if system=='de' and 'Hbf' in name: expanded=name.replace('Hbf','Hauptbahnhof')
   elif system=='de':expanded=name.replace('Hauptbahnhof','Hbf')
   else:expanded=''
   if system=='us':expanded=name.replace(' Amtrak','').replace(' Station','')
   alias=aliases.get(code,'')
   result.append([name,norm(name),round(lat*1e7),round(lon*1e7),system+':'+code,display, norm(alias+' '+expanded),norm(code.split(':')[-1].removeprefix('OCE') if hasattr(str,'removeprefix') else code.split(':')[-1].replace('OCE',''))])
 assert len(set(x[4] for x in result))==len(result)
 (folder/'index.json').write_text(json.dumps(result,separators=(',',':'),ensure_ascii=False))
 print('station identifiers',len(result),collections.Counter(x[5] for x in result))
if __name__=='__main__':
 import sys
 build_index(Path(sys.argv[1]))
