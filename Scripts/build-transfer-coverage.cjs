const fs=require("node:fs"),path=require("node:path");
const web=path.join(__dirname,"../Web");
require("../Web/station-directory/paths/manifest.js");
const missing={};
for(const file of new Set(Object.values(atlasPathManifest.groups))){
 const pack=JSON.parse(fs.readFileSync(path.join(web,"station-directory/paths",file)));
 for(const row of Object.values(pack.trains).flat()){
  const gaps=row.p.flatMap((idx,i)=>idx<0||!pack.paths[idx]?[i]:[]);
  if(gaps.length)missing[row.id]=gaps;
 }
}
fs.writeFileSync(path.join(web,"games/transfer-coverage.js"),"globalThis.transferCoverage="+JSON.stringify({edition:atlasPathManifest.edition,missing})+";\n");
console.log(Object.keys(missing).length);
