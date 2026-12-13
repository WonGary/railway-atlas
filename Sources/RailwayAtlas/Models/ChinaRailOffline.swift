import Foundation
import CryptoKit
import RailwayCore

enum ChinaRailOffline {
    static let folder = MapContextFiles.directory.appendingPathComponent("rail-offline")
    static func read<T:Decodable>(_ type:T.Type,_ name:String) throws -> T {
        try JSONDecoder().decode(type,from:Data(contentsOf:folder.appendingPathComponent(name),options:.mappedIfSafe))
    }
    struct Line:Decodable,Sendable,Identifiable {
        let id,name,kind:String, bucket:Int, box:[Double], stops,ways:Int
        init(from decoder:Decoder)throws {
            var a=try decoder.unkeyedContainer()
            id=try a.decode(String.self);name=try a.decode(String.self);kind=try a.decode(String.self)
            bucket=try a.decode(Int.self);box=try a.decode([Double].self);stops=try a.decode(Int.self);ways=try a.decode(Int.self)
        }
    }
    struct Catalog:Decodable,Sendable {let version:String,lines:[Line],aliases:[String:String]}
    struct Stop:Decodable,Sendable {
        let osm:Int,name:String,point:Coordinate,kind:String
        init(from decoder:Decoder)throws {
            var a=try decoder.unkeyedContainer()
            osm=try a.decode(Int.self);name=try a.decode(String.self)
            point=Coordinate(try a.decode(Double.self),try a.decode(Double.self));kind=try a.decode(String.self)
        }
        var pin:RailStation {
            RailStation(id:"cn-node:\(osm)",name:name,coordinate:point,tags:["railway":kind,"source":"OpenStreetMap","atlas:stationRef":"node/\(osm)","atlas:osm":"node/\(osm)"])
        }
    }
    struct Entry:Decodable,Sendable {
        let stop:Stop, ids:[String]
        init(from d:Decoder)throws {
            stop=try Stop(from:d);var a=try d.unkeyedContainer()
            _=try a.decode(Int.self);_=try a.decode(String.self);_=try a.decode(Double.self);_=try a.decode(Double.self);_=try a.decode(String.self)
            ids=try a.decode([String].self)
        }
    }
    struct Drawing:Decodable,Sendable {
        let parts:[String],stops,connections:[Stop],relations:[Int],order:String
    }
    static let catalog = try? read(Catalog.self,"catalog.json")
    static let byID = Dictionary((catalog?.lines ?? []).map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
    static let byName = Dictionary(grouping:catalog?.lines ?? [],by:\.name)
    static let entries = (try? read([Entry].self,"pins.json")) ?? []
    static let atName = Dictionary(grouping:entries,by:{$0.stop.name})
    static let atID = Dictionary(entries.map{($0.stop.pin.id,$0)},uniquingKeysWith:{a,_ in a})
    static func resolve(_ text:String, near p:Coordinate?=nil)->Line? {
        let title=catalog?.aliases[text] ?? text
        if let row=byID[title]{return row}
        let opts=byName[title] ?? []
        if opts.count==1{return opts.first}
        guard let p else{return nil}
        let matches=opts.filter{$0.box.count==4 && p.latitude >= $0.box[0]-0.02 && p.longitude >= $0.box[1]-0.02 && p.latitude <= $0.box[2]+0.02 && p.longitude <= $0.box[3]+0.02}
        return matches.count==1 ? matches.first:nil
    }
    static func members(_ name:String,at p:Coordinate)->[Line] {
        let matches=(atName[name] ?? []).filter{RailTrackJourney.metres($0.stop.point,p)<300}
        return Set(matches.flatMap(\.ids)).compactMap{byID[$0]}.sorted{$0.name<$1.name}
    }
    static func drawing(_ row:Line)throws->Drawing?{
        try read([String:Drawing].self,String(format:"shape-%02d.json",row.bucket))[row.id]
    }
    struct Coarse:Decodable,Sendable {
        let id:String,parts:[String]
        init(from decoder:Decoder)throws {var a=try decoder.unkeyedContainer();id=try a.decode(String.self);parts=try a.decode([String].self)}
    }
    static func coarseLines() -> [RailLine] {
        ((try? read([Coarse].self,"coarse.json")) ?? []).flatMap { group -> [RailLine] in
            guard let row=byID[group.id] else{return []}
            return group.parts.enumerated().compactMap { i,s in
                guard let pts=try? NationalJourneyPaths.decode(s,densify:false),pts.count>=2 else{return nil}
                return RailLine(id:"cn-over:\(group.id):\(i)",name:row.name,coordinates:pts,
                    tags:["railway":"rail","name":row.name,"atlas:offlineID":row.id,"source":"© OpenStreetMap contributors"])
            }
        }
    }
    struct Cell:Codable,Sendable { let path:String,bytes:Int,sha256,region:String }
    struct Manifest:Decodable,Sendable { let schema,zoom,extent:Int,version:String,cells:[String:Cell],regions:[String:String] }
    static let manifest=try? read(Manifest.self,"packs.json")
    static let source=URL(string:"https://wongary.github.io/railway-atlas/")!
    static func cellPoint(_ x:Double,_ y:Double)->Coordinate {
        Coordinate(atan(sinh(.pi*(1-2*y/128)))*180 / .pi,x/128*360-180)
    }
    static func tileBounds(_ key:String)->MapBounds? {
        let a=key.split(separator:"/").compactMap{Double($0)};guard a.count==2 else{return nil}
        let nw=cellPoint(a[0],a[1]),se=cellPoint(a[0]+1,a[1]+1)
        return MapBounds(south:se.latitude,west:nw.longitude,north:nw.latitude,east:se.longitude)
    }
    struct DetailRow:Decodable {
        let id:Int,name,speed,usage,service:String,box:[Int],shape:String
        init(from decoder:Decoder)throws {
            var a=try decoder.unkeyedContainer()
            id=try a.decode(Int.self);name=try a.decode(String.self);speed=try a.decode(String.self);usage=try a.decode(String.self);service=try a.decode(String.self)
            box=[try a.decode(Int.self),try a.decode(Int.self),try a.decode(Int.self),try a.decode(Int.self)];shape=try a.decode(String.self)
            guard a.isAtEnd,id>0,box[0]<=box[2],box[1]<=box[3] else{throw DataError.invalid("轨道行格式无效")}
        }
        var validShape:Bool {
            var values=0,cont=0
            for c in shape.utf8 {
                guard (63...126).contains(c),cont<=6 else{return false}
                if c>=95{cont+=1}else{cont=0;values+=1}
            }
            return cont==0 && values>=4 && values.isMultiple(of:2)
        }
        func line(_ tile:[Int])->RailLine?{
            var pts:[Coordinate]=[],x=0,y=0,v=0,k=0,axis=false
            for c in shape.utf8 {
                let n=Int(c)-63;guard (0...63).contains(n),k<=30 else{return nil}
                v|=(n&31)<<k;if n>=32{k+=5;continue};let delta=(v>>1) ^ -(v&1);v=0;k=0
                if axis{y+=delta;pts.append(ChinaRailOffline.cellPoint(Double(tile[0])+Double(x)/262144,Double(tile[1])+Double(y)/262144))}else{x+=delta};axis.toggle()
            }
            guard !axis,k==0,pts.count>=2 else{return nil}
            var tags=["railway":"rail","source":"© OpenStreetMap contributors"]
            for (key,val) in [("name",name),("maxspeed",speed),("usage",usage),("service",service)] where !val.isEmpty{tags[key]=val}
            return RailLine(id:"way/\(id)",name:name.isEmpty ? "铁路":name,coordinates:pts,tags:tags)
        }
    }
}

actor ChinaRailPackStore {
    typealias CN=ChinaRailOffline
    static let shared=ChinaRailPackStore()
    struct Installed:Codable,Sendable { var cells:[String:String]=[:],regions:[String:String]=[:] }
    let root:URL
    private var inFlight=false
    private var cache:[String:[CN.DetailRow]]=[:]
    init(root:URL? = nil){
        let args=CommandLine.arguments
        if let root{self.root=root}
        else if let i=args.firstIndex(of:"--ui-smoke"),args.indices.contains(i+1) {
            self.root=URL(fileURLWithPath:args[i+1]).appendingPathComponent("NationalRail-v1")
        }else{self.root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RailwayAtlas/NationalRail-v1",isDirectory:true)}
    }
    func installed()->Installed { (try? JSONDecoder().decode(Installed.self,from:Data(contentsOf:root.appendingPathComponent("active.json")))) ?? Installed() }
    func install(_ scope:String,manifest:CN.Manifest,source:URL=CN.source,
                 fetch:@Sendable (URL) async throws->Data = { url in
                     var req=URLRequest(url:url);req.cachePolicy = .reloadIgnoringLocalCacheData;req.timeoutInterval=35
                     let (data,res)=try await URLSession.shared.data(for:req)
                     guard let h=res as? HTTPURLResponse,h.statusCode==200 else{throw DataError.invalid("细轨下载失败")}
                     return data
                 },progress:@Sendable (Int,Int) async->Void) async throws {
        guard !inFlight,manifest.schema==1,manifest.zoom==7,manifest.extent==262144,scope=="all" || manifest.regions[scope] != nil else{throw DataError.invalid("下载忙或清单不兼容")}
        inFlight=true;defer{inFlight=false}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let entries=manifest.cells.filter{scope=="all" || $0.value.region==scope}.sorted{$0.key<$1.key}
        let total=entries.reduce(0){$0+$1.value.bytes};var done=0,next=installed()
        for (key,e) in entries {
            try Task.checkCancellation()
            guard e.bytes>0,e.bytes<16_000_000,e.sha256.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
                  e.path.range(of:"^data/rail/(?:detail|offline-detail)/[0-9]+-[0-9]+-[0-9a-f]+\\.json$",options:.regularExpression) != nil
            else{throw DataError.invalid("细轨分片清单无效")}
            let object=root.appendingPathComponent(e.sha256+".json")
            func valid(_ d:Data)->Bool {d.count==e.bytes && SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==e.sha256}
            let cached=(try? Data(contentsOf:object,options:.mappedIfSafe)).flatMap{valid($0) ? $0:nil}
            let bytes:Data
            if let cached{bytes=cached}else{
                bytes=try await fetch(source.appendingPathComponent(e.path))
                guard valid(bytes) else{throw DataError.invalid("细轨 SHA-256 校验失败，仍保留已安装版本")}
            }
            guard let rows=try? JSONDecoder().decode([CN.DetailRow].self,from:bytes),
                  !rows.isEmpty,rows.allSatisfy(\.validShape) else{throw DataError.invalid("轨道分片格式无效，仍保留已安装版本")}
            if cached==nil{try bytes.write(to:object,options:.atomic)}
            next.cells[key]=e.sha256;next.regions[e.region]=manifest.version;done+=e.bytes;await progress(done,total)
        }
        try Task.checkCancellation()
        try JSONEncoder().encode(next).write(to:root.appendingPathComponent("active.json"),options:.atomic)
        cache.removeAll()
    }
    func visible(_ bounds:MapBounds,installed a:Installed,zoom:Double)throws->[RailLine] {
        guard zoom>=9 else{return []}
        var result:[RailLine]=[],seen=Set<Int>()
        for (key,sha) in a.cells.sorted(by:{$0.key<$1.key}){
            guard let box=CN.tileBounds(key),box.intersects(bounds),sha.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else{continue}
            let tile=key.split(separator:"/").compactMap{Int($0)};guard tile.count==2 else{continue}
            let rows:[CN.DetailRow]
            if let hit=cache[sha]{rows=hit}else{
                rows=try JSONDecoder().decode([CN.DetailRow].self,from:Data(contentsOf:root.appendingPathComponent(sha+".json"),options:.mappedIfSafe))
                if cache.count>=6{cache.removeAll(keepingCapacity:true)};cache[sha]=rows
            }
            for r in rows{
                try Task.checkCancellation()
                if zoom<12 && !r.service.isEmpty{continue}
                let nw=CN.cellPoint(Double(tile[0])+Double(r.box[0])/262144,Double(tile[1])+Double(r.box[1])/262144)
                let se=CN.cellPoint(Double(tile[0])+Double(r.box[2])/262144,Double(tile[1])+Double(r.box[3])/262144)
                guard bounds.intersects(MapBounds(south:se.latitude,west:nw.longitude,north:nw.latitude,east:se.longitude)),
                      seen.insert(r.id).inserted,let line=r.line(tile) else{continue}
                result.append(line)
            }
        }
        return result
    }
}
