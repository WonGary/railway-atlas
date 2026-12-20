import Foundation
import CryptoKit
import RailwayCore

enum ChinaRailOffline {
    static let bundledFolder = MapContextFiles.directory.appendingPathComponent("rail-offline")
    static let folder = selectedFolder(in:ChinaRailPackStore.defaultRoot,bundled:bundledFolder)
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
    struct Cell:Codable,Sendable,Equatable { let path:String,bytes:Int,sha256,region:String }

    struct Asset:Codable,Sendable,Equatable {
        let bytes:Int,sha256:String
        var valid:Bool { (1...16_000_000).contains(bytes) && sha256.range(of:"^[a-f0-9]{64}$",options:.regularExpression) != nil }
        func matches(_ data:Data)->Bool {
            data.count==bytes && SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==sha256
        }
    }
    static let baseNames = ["catalog.json","pins.json","coarse.json"] + (0..<16).map{String(format:"shape-%02d.json",$0)}
    struct Manifest:Codable,Sendable {
        let schema,zoom,extent:Int,version:String,cells:[String:Cell],regions:[String:String]
        var revision:Int?
        var geometryDate:String?
        var baseFiles:[String:Asset]?
        func validate(after old:Manifest)throws {
            let invalid=DataError.invalid("全国铁路清单不完整或不兼容")
            guard schema==1,zoom==7,extent==262144,
                  version.range(of:"^cn1-[a-f0-9]{14}$",options:.regularExpression) != nil,
                  let revision,revision>0,let geometryDate,geometryDate.range(of:"^[0-9]{4}-[0-9]{2}-[0-9]{2}$",options:.regularExpression) != nil,
                  let baseFiles,Set(baseFiles.keys)==Set(baseNames),baseFiles.values.allSatisfy(\.valid),
                  (1...2048).contains(cells.count),(1...64).contains(regions.count),
                  Set(cells.values.map(\.region))==Set(regions.keys),
                  Set(old.regions.keys).isSubset(of:regions.keys),cells.count*10>=old.cells.count*9 else{throw invalid}
            guard revision >= (old.revision ?? 0),geometryDate >= (old.geometryDate ?? "") else {
                throw DataError.invalid("官网清单较旧，未降级")
            }
            if revision==old.revision && (old.version != version || old.cells != cells || old.baseFiles != baseFiles){throw invalid}
            var size=baseFiles.values.reduce(0){$0+$1.bytes}
            for (key,c) in cells {
                let tile=key.split(separator:"/").compactMap{Int($0)}
                guard tile.count==2,tile.allSatisfy({(0..<128).contains($0)}),key=="\(tile[0])/\(tile[1])",
                      Asset(bytes:c.bytes,sha256:c.sha256).valid,
                      c.path=="data/rail/detail/\(tile[0])-\(tile[1])-\(c.sha256.prefix(12)).json" ||
                      c.path=="data/rail/offline-detail/\(tile[0])-\(tile[1])-\(c.sha256.prefix(14)).json" else{throw invalid}
                size+=c.bytes
            }
            guard size<=160_000_000 else{throw invalid}
        }
    }
    static func selectedFolder(in root:URL,bundled:URL)->URL {
        // The catalog and all its indexes stay pinned together for this launch.
        guard let saved=try? ChinaRailPackStore.load(root),let key=saved.bundle,
              UUID(uuidString:key) != nil else{return bundled}
        let candidate=root.appendingPathComponent(key)
        do {
            func manifestAt(_ folder:URL)throws->Manifest {
                try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:folder.appendingPathComponent("packs.json")))
            }
            let next=try manifestAt(candidate),built=try manifestAt(bundled)
            guard let sequence=next.revision,sequence==saved.revision,sequence>(built.revision ?? 0) else{return bundled}
            try next.validate(after:built)
            for (name,asset) in next.baseFiles ?? [:] {
                if !asset.matches(try Data(contentsOf:candidate.appendingPathComponent(name))){return bundled}
            }
            return candidate
        }catch{return bundled}
    }
    static func validateDirectory(_ folder:URL,manifest:Manifest)throws {
        func load<T:Decodable>(_ name:String,_ type:T.Type)throws->T {
            try JSONDecoder().decode(type,from:Data(contentsOf:folder.appendingPathComponent(name)))
        }
        let invalid=DataError.invalid("线路目录与站点或轨迹不一致")
        let c=try load("catalog.json",Catalog.self),ids=Set(c.lines.map(\.id))
        let entries=try load("pins.json",[Entry].self),coarse=try load("coarse.json",[Coarse].self)
        guard c.version==manifest.version,!ids.isEmpty,ids.count==c.lines.count,!entries.isEmpty,!coarse.isEmpty,
              entries.allSatisfy({$0.stop.point.isValid && $0.ids.allSatisfy(ids.contains)}),
              c.lines.allSatisfy({(0..<16).contains($0.bucket) && $0.box.count==4}) else{throw invalid}
        let pins=Dictionary(entries.map{($0.stop.osm,$0.stop.name)},uniquingKeysWith:{a,_ in a})
        func verify(_ parts:[String])throws {
            guard !parts.isEmpty else{throw invalid}
            for p in parts {
                let points=try NationalJourneyPaths.decode(p,densify:false)
                guard points.count>=2,points.allSatisfy(\.isValid) else{throw invalid}
            }
        }
        for group in coarse {
            guard ids.contains(group.id) else{throw invalid}
            try verify(group.parts)
        }
        for i in 0..<16 {
            let shapes=try load(String(format:"shape-%02d.json",i),[String:Drawing].self)
            let rows=c.lines.filter{$0.bucket==i}
            guard shapes.count==rows.count else{throw invalid}
            for line in rows {
                guard let drawing=shapes[line.id],drawing.stops.count==line.stops,
                      (drawing.stops+drawing.connections).allSatisfy({$0.point.isValid && pins[$0.osm]==$0.name}) else{throw invalid}
                try verify(drawing.parts)
            }
        }
    }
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
    struct Installed:Codable,Sendable { var cells:[String:String]=[:],regions:[String:String]=[:]
        var revision:Int?
        var bundle:String?
        var all:Bool?
    }
    let root:URL
    private var inFlight=false
    private var cache:[String:[CN.DetailRow]]=[:]
    nonisolated static var defaultRoot:URL {
        let args=CommandLine.arguments
        if let i=args.firstIndex(of:"--ui-smoke"),args.indices.contains(i+1) {
            return URL(fileURLWithPath:args[i+1]).appendingPathComponent("NationalRail-v1")
        }
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RailwayAtlas/NationalRail-v1",isDirectory:true)
    }
    init(root:URL?=nil){self.root=root ?? Self.defaultRoot}
    func installed()->Installed { (try? Self.load(root)) ?? Installed() }
    struct Update:Sendable {
        let files,grids,bytes:Int
        let changed,reopen,legacy:Bool
        let date:String
        var summary:String {String(format:"%d 个目录文件、%d 个网格 · %.2f MB",files,grids,Double(bytes)/1e6)}
    }
    nonisolated static func load(_ root:URL)throws->Installed {
        let file=root.appendingPathComponent("active.json")
        guard FileManager.default.fileExists(atPath:file.path) else{return Installed()}
        return try JSONDecoder().decode(Installed.self,from:Data(contentsOf:file))
    }
    nonisolated static func download(_ url:URL,_ limit:Int)async throws->Data {
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:30)
        request.httpShouldHandleCookies=false
        let (bytes,response)=try await URLSession.shared.bytes(for:request)
        defer{bytes.task.cancel()}
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url==url,response.expectedContentLength<=limit else {
            let status=(response as? HTTPURLResponse)?.statusCode ?? 0
            throw DataError.invalid(status==403 ? "官网拒绝访问（HTTP 403）" : "未能读取官方资料（HTTP \(status)）")
        }
        var data=Data()
        for try await byte in bytes {
            guard data.count<limit else{throw DataError.invalid("更新文件超过清单大小")}
            data.append(byte)
        }
        return data
    }
    func sync(apply:Bool,current:CN.Manifest,folder:URL=CN.folder,
              fetch:@Sendable(URL,Int)async throws->Data=ChinaRailPackStore.download,
              progress:@Sendable(Int,Int)async->Void={_,_ in})async throws->Update {
        guard !inFlight else{throw DataError.invalid("正在更新全国铁路")}
        inFlight=true;defer{inFlight=false}
        let prior=try Self.load(root)
        let base=CN.source.appendingPathComponent("station-directory/rail-offline")
        let raw=try await fetch(base.appendingPathComponent("packs.json"),512_000)
        var next=try JSONDecoder().decode(CN.Manifest.self,from:raw)
        // The original public endpoint predates revision numbers. It can verify
        // unchanged detail grids, but never replace a newer base directory.
        let legacy=next.revision==nil
        if legacy {
            guard next.schema==1,next.zoom==7,next.extent==262144,next.cells==current.cells else{
                throw DataError.invalid("官网还没有兼容的新清单，已保留本机目录")
            }
            next=current
        }
        try next.validate(after:current)
        guard (next.revision ?? 0)>=(prior.revision ?? 0) else{throw DataError.invalid("官网版本低于已保存版本，稍后重试")}
        guard let assets=next.baseFiles,let revision=next.revision else{throw DataError.invalid("缺少目录版本")}
        let all=prior.all ?? current.cells.keys.allSatisfy{prior.cells[$0] != nil}
        let regions=Set(prior.regions.keys).union(prior.cells.keys.compactMap{current.cells[$0]?.region})
        let entries=next.cells.filter{all || regions.contains($0.value.region)}
        guard regions.isSubset(of:next.regions.keys),entries.count*10>=prior.cells.count*9 else {
            throw DataError.invalid("已保存地区覆盖不完整")
        }
        let newBase=revision>(current.revision ?? 0)
        let files=assets.filter{current.baseFiles?[$0.key] != $0.value}
        var changed:[CN.Cell]=[]
        var selection=prior
        selection.cells=entries.mapValues(\.sha256)
        selection.regions=Dictionary(uniqueKeysWithValues:Set(entries.values.map(\.region)).map{($0,next.version)})
        selection.all=all;selection.revision=revision
        for (_,cell) in entries.sorted(by:{$0.key<$1.key}) {
            try Task.checkCancellation()
            let asset=CN.Asset(bytes:cell.bytes,sha256:cell.sha256)
            let file=root.appendingPathComponent(cell.sha256+".json")
            if let data=try? Data(contentsOf:file,options:.mappedIfSafe),asset.matches(data){continue}
            changed.append(cell)
        }
        let total=changed.reduce(0){$0+$1.bytes}+files.values.reduce(0){$0+$1.bytes}
        let result=Update(files:files.count,grids:changed.count,bytes:total,
            changed:newBase || !changed.isEmpty || selection.cells != prior.cells,reopen:newBase,legacy:legacy,date:next.geometryDate ?? "")
        guard apply,result.changed else{return result}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var done=0
        let stage=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        var committed=false
        defer{if newBase && !committed{try? FileManager.default.removeItem(at:stage)}}
        if newBase {
            try FileManager.default.createDirectory(at:stage,withIntermediateDirectories:false)
            for name in CN.baseNames {
                try Task.checkCancellation()
                guard let asset=assets[name] else{throw DataError.invalid("目录缺少分片")}
                let target=stage.appendingPathComponent(name)
                if let old=try? Data(contentsOf:folder.appendingPathComponent(name)),asset.matches(old){
                    try old.write(to:target)
                }else{
                    let data=try await fetch(base.appendingPathComponent(name),asset.bytes)
                    guard asset.matches(data) else{throw DataError.invalid("目录校验失败")}
                    try data.write(to:target);done+=data.count;await progress(done,total)
                }
            }
            try CN.validateDirectory(stage,manifest:next)
            try raw.write(to:stage.appendingPathComponent("packs.json"))
            selection.bundle=stage.lastPathComponent
        }
        for cell in changed {
            try Task.checkCancellation()
            let data=try await fetch(CN.source.appendingPathComponent(cell.path),cell.bytes)
            guard CN.Asset(bytes:cell.bytes,sha256:cell.sha256).matches(data),
                  let rows=try? JSONDecoder().decode([CN.DetailRow].self,from:data),
                  !rows.isEmpty,rows.allSatisfy(\.validShape) else{throw DataError.invalid("细轨分片校验失败")}
            try data.write(to:root.appendingPathComponent(cell.sha256+".json"),options:.atomic)
            done+=data.count;await progress(done,total)
        }
        try Task.checkCancellation()
        try JSONEncoder().encode(selection).write(to:root.appendingPathComponent("active.json"),options:.atomic)
        committed=true;cache.removeAll()
        return result
    }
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
        let total=entries.reduce(0){$0+$1.value.bytes};var done=0,next=try Self.load(root)
        guard (next.revision ?? 0)<=(manifest.revision ?? 0) else{throw DataError.invalid("重开应用后使用新版线路目录")}
        if scope=="all" {next.all=true;next.cells=[:];next.regions=[:]}
        else if next.all==nil{next.all=false}
        next.revision=manifest.revision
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
