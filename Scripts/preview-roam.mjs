// node Scripts/preview-roam.mjs [port]
import http from "node:http";
import {createReadStream,realpathSync,statSync} from "node:fs";
import {extname,join,sep} from "node:path";
import {fileURLToPath} from "node:url";
const root=realpathSync(fileURLToPath(new URL("../Web",import.meta.url)));
const port=Number(process.argv[2]||18773);
const mime={".html":"text/html; charset=utf-8",".js":"text/javascript; charset=utf-8",".mjs":"text/javascript; charset=utf-8",
  ".css":"text/css; charset=utf-8",".json":"application/json",".png":"image/png",".svg":"image/svg+xml",".webmanifest":"application/manifest+json",
  ".woff2":"font/woff2",".ttf":"font/ttf",".wasm":"application/wasm",".pbf":"application/x-protobuf",".zip":"application/zip"};
const server=http.createServer((req,res)=>{
  if(!["GET","HEAD"].includes(req.method))return res.writeHead(405).end();
  let file,info;
  try{
    const url=new URL(req.url,"http://127.0.0.1");
    const target=decodeURIComponent(url.pathname);
    file=realpathSync(join(root,target,target.endsWith("/")?"index.html":""));
    if(!file.startsWith(root+sep)) throw Error();
    info=statSync(file);if(!info.isFile())throw Error();
  } catch {return res.writeHead(404).end();}
  res.writeHead(200,{"Content-Length":info.size,"Cache-Control":"no-cache","Content-Type":mime[extname(file)]||"application/octet-stream"});
  if(req.method==="HEAD")return res.end();
  const stream=createReadStream(file);
  stream.on("error",()=>res.destroy()).pipe(res);
  res.on("close",()=>stream.destroy());
});
server.listen(port,"127.0.0.1",()=>console.log("http://127.0.0.1:"+port+"/#passport"));
