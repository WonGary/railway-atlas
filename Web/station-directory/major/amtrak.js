// Build the Amtrak rail timetable on this device from the operator's GTFS file.
// No executable code is read from feeds. Only the named CSV entries are used.
globalThis.AmtrakFeed=(()=>{
 const endpoint="https://content.amtrak.com/content/gtfs/GTFS.zip";
 const reject=()=>{throw Error("Amtrak 文件不完整或格式已变，原有时刻表已保留。")};
 const table=Uint32Array.from({length:256},(_,i)=>{for(let j=0;j<8;j++)i=(i>>>1)^((i&1)?0xedb88320:0);return i});
 function readZip(bytes){
   if(!(bytes instanceof Uint8Array)||bytes.length<22||bytes.length>64*1024*1024)reject();
   const d=new DataView(bytes.buffer,bytes.byteOffset,bytes.length);
   const u16=i=>d.getUint16(i,true),u32=i=>d.getUint32(i,true);
   let last=bytes.length-22;
   while(last>=Math.max(0,bytes.length-65557)&&!(u32(last)===0x06054b50&&last+22+u16(last+20)===bytes.length))last--;
   if(last<Math.max(0,bytes.length-65557)||u32(last+4)!==0||u16(last+10)>128)reject();
   const files=new Map(),start=u32(last+16);
   let p=start;
   if(p+u32(last+12)!==last)reject();
   for(let j=0;j<u16(last+10);j++){
     if(p+46>last||u32(p)!==0x02014b50)reject();
     const size=u32(p+24),nameLen=u16(p+28),address=u32(p+42);
     if(nameLen>255||p+46+nameLen>last)reject();
     const name=String.fromCharCode(...bytes.subarray(p+46,p+46+nameLen));
     if(/^(agency|feed_info|calendar|calendar_dates|routes|trips|stop_times|stops|shapes)\.txt$/.test(name)){
       // The official ZIP uses the stored method. Reject other formats before allocating.
       if(u16(p+10)!==0||u16(p+8)&1||size!==u32(p+20)||address+30>start||
          u32(address)!==0x04034b50||u16(address+8)!==0||u16(address+6)&1||
          nameLen!==u16(address+26)||files.has(name)||size>(name==="shapes.txt"?40:10)*1024*1024)reject();
       const head=address+30,at=head+nameLen+u16(address+28);
       if(at+size>start||name!==String.fromCharCode(...bytes.subarray(head,head+nameLen)))reject();
       let crc=0xffffffff;
       for(let i=at;i<at+size;i++)crc=(crc>>>8)^table[(crc^bytes[i])&255];
       if(((crc^0xffffffff)>>>0)!==u32(p+16))reject();
       files.set(name,bytes.subarray(at,at+size));
     }
     p+=46+nameLen+u16(p+30)+u16(p+32);
   }
   if(p!==last)reject();
   return files;
 }
 function text(bytes){
   if(typeof TextDecoder==="function")return new TextDecoder("utf-8",{fatal:true}).decode(bytes);
   const chunks=[];
   for(let i=0;i<bytes.length;i+=8192)chunks.push(String.fromCharCode(...bytes.subarray(i,i+8192)));
   const s=chunks.join("");if(!/[\x80-\xff]/.test(s))return s;
   return decodeURIComponent(s.replace(/[%\x80-\xff]/g,c=>"%"+c.charCodeAt(0).toString(16).padStart(2,"0")));
 }
 function line(s){
   if(!s.includes('"'))return s.split(",");
   const row=[];let v="",quoted=false;
   for(let i=0;i<s.length;i++){
     if(s[i]==='"'){if(quoted&&s[i+1]==='"'){v+='"';i++}else quoted=!quoted}
     else if(s[i]===","&&!quoted){row.push(v);v=""}else v+=s[i];
   }
   if(quoted)reject();row.push(v);return row;
 }
 function parse(bytes){
   const files=readZip(bytes);
   function rows(name,callback){
     const b=files.get(name+".txt");if(!b)reject();
     const raw=text(b).replace(/^\uFEFF/,"");
     const end=raw.indexOf("\n");if(end<0)reject();
     const head=line(raw.slice(0,end).trim());if(head.length>80)reject();
     let p=end+1;
     while(p<raw.length){
       const stop=raw.indexOf("\n",p),to=stop<0?raw.length:stop;
       if(to-p>32768)reject();
       const s=raw.slice(p,to).trim();p=to+1;if(!s)continue;
       const values=line(s);if(head.length!==values.length)reject();
       const r=Object.create(null);
       for(let n=0;n<head.length;n++)r[head[n]]=values[n];
       callback(r);
     }
   }
   let info;rows("feed_info",r=>info=r);
   if(info?.feed_publisher_name!=="Amtrak")reject();
   const iso=s=>{if(!/^\d{8}$/.test(s))reject();return Date.parse(s.slice(0,4)+"-"+s.slice(4,6)+"-"+s.slice(6)+"T00:00Z")};
   const begin=iso(info.feed_start_date),end=iso(info.feed_end_date);
   if(!(end>begin&&end-begin<500*86400000))reject();
   const dates=[];
   for(let t=begin-4*86400000;t<=end;t+=86400000)dates.push(new Date(t).toISOString().slice(0,10).replaceAll("-",""));
   const week=dates.map(d=>["sunday","monday","tuesday","wednesday","thursday","friday","saturday"][new Date(iso(d)).getUTCDay()]);
   const calendars=new Map(),routes=new Map(),trips=new Map(),stops=new Map(),shapeKeys=new Set();
   let agency=false;
   rows("agency",r=>{if(r.agency_id==="51"&&r.agency_name==="Amtrak"&&r.agency_timezone==="America/New_York")agency=true});
   if(!agency)reject();
   if(files.has("calendar.txt"))rows("calendar",r=>{
     if(calendars.size>=5000||calendars.has(r.service_id))reject();
     calendars.set(r.service_id,dates.map((d,i)=>d>=r.start_date&&d<=r.end_date&&r[week[i]]==="1"?1:0));
   });
   if(files.has("calendar_dates.txt"))rows("calendar_dates",r=>{
     const i=dates.indexOf(r.date);if(i<0)return;
     if(!calendars.has(r.service_id))calendars.set(r.service_id,dates.map(()=>0));
     if(!["1","2"].includes(r.exception_type)||calendars.size>5000)reject();
     calendars.get(r.service_id)[i]=r.exception_type==="1"?1:0;
   });
   rows("routes",r=>{if(r.agency_id==="51"&&r.route_type==="2")routes.set(r.route_id,r)});
   rows("stops",r=>{
     if(!/^[A-Z0-9]{2,6}$/.test(r.stop_id)||Math.abs(+r.stop_lat)>85||Math.abs(+r.stop_lon)>180||
        !Number.isFinite(+r.stop_lat+ +r.stop_lon)||!r.stop_name)reject();
     stops.set(r.stop_id,[r.stop_name,+r.stop_lat,+r.stop_lon,r.stop_timezone||"America/New_York",r.stop_id]);
   });
   rows("trips",r=>{
     if(!routes.has(r.route_id))return;
     if(!calendars.has(r.service_id)||trips.has(r.trip_id)||trips.size>12000)reject();
     if(!calendars.get(r.service_id).includes(1))return;
     trips.set(r.trip_id,{...r,calls:[]});if(r.shape_id)shapeKeys.add(r.shape_id);
   });
   rows("stop_times",r=>{
     const trip=trips.get(r.trip_id);if(!trip)return;
     if(!stops.has(r.stop_id)||!Number.isSafeInteger(+r.stop_sequence)||trip.calls.length>800)reject();
     const clock=value=>{
       if(!value)return -1;
       const [h,m,s]=value.split(":").map(Number);
       if(!Number.isInteger(h)||!Number.isInteger(m)||!Number.isInteger(s)||h<0||h>120||m<0||m>=60||s<0||s>=60)reject();
       return h*3600+m*60+s;
     };
     const arrival=(!r.drop_off_type||r.drop_off_type==="0")?clock(r.arrival_time):-1;
     const departure=(!r.pickup_type||r.pickup_type==="0")?clock(r.departure_time):-1;
     trip.calls.push([+r.stop_sequence,r.stop_id,arrival,departure]);
   });
   const shapes=Object.create(null),seq=new Map();
   if(files.has("shapes.txt"))rows("shapes",r=>{
     if(!shapeKeys.has(r.shape_id))return;
     const id=r.shape_id,lat=+r.shape_pt_lat,lon=+r.shape_pt_lon,n=+r.shape_pt_sequence;
     if(!/^\d+$/.test(id)||!Number.isFinite(lat+lon+n)||Math.abs(lat)>85||Math.abs(lon)>180||n<=(seq.get(id)??-1))reject();
     seq.set(id,n);(shapes[id]??=[]).push([Math.round(lat*1e5)/1e5,Math.round(lon*1e5)/1e5]);
   });
   const days=[],patterns=[],platforms=[],stations=Object.create(null),runs=[],index=Object.create(null),pids=new Map();
   for(const [id,t]of trips){
     const calls=t.calls.sort((a,b)=>a[0]-b[0]);
     if(calls.length<2||calls.some((r,i)=>i&&r[0]===calls[i-1][0]))reject();
     const cal=calendars.get(t.service_id).join("");let ci=days.indexOf(cal);if(ci<0)ci=days.push(cal)-1;
     const path=calls.map(([,k])=>{
       if(!pids.has(k)){pids.set(k,platforms.length);platforms.push([k,k,""]);stations[k]=stops.get(k)}
       return pids.get(k);
     });
     for(const k of new Set(calls.map(c=>c[1])))(index[k]??=[]).push(runs.length);
     const route=routes.get(t.route_id),label=route.route_short_name||route.route_long_name;
     const arrivals=calls.map(c=>c[2]);arrivals[0]=-1;
     const times=calls.map(c=>c[3]);times[times.length-1]=-1;
     runs.push([id,ci,patterns.push(path)-1,times,label,t.trip_short_name||"",t.trip_headsign||stops.get(calls.at(-1)[1])[0],
       "Amtrak",route.route_long_name,t.route_id,t.shape_id||null,arrivals,"America/New_York"]);
   }
   if(!runs.length||!stations.NYP||!stations.WAS)reject();
   return {version:info.feed_version,valid:[info.feed_start_date,info.feed_end_date],provider:"us",days,dates,patterns,platforms,stations,index,runs,shapes};
 }
 function index(pack){
   return Object.values(pack.stations).map(([name,y,x,zone,code])=>[
      name,name.normalize("NFKD").toLowerCase().replace(/[^\p{L}\p{N}]/gu,""),
      Math.round(y*1e7),Math.round(x*1e7),"us:"+code,"Amtrak","",code.toLowerCase()
   ]);
 }
 return {endpoint,parse,index};
})();
