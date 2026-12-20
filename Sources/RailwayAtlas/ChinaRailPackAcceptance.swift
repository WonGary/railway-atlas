#if os(macOS)
import AppKit
import CryptoKit
import Foundation
import RailwayCore

@MainActor enum ChinaRailPackAcceptance {
    static func run(_ store:RailwayMapStore,window:NSWindow?,directory:URL,web:URL)async throws {
        func check(_ ok:Bool,_ message:String)throws{if !ok{throw DataError.invalid(message)}}
        func wait(_ test:()->Bool)async throws{
            for _ in 0..<160 {if test(){return};try await Task.sleep(for:.milliseconds(50))}
            throw DataError.invalid("等待窗口数据超时")
        }
        guard let window,let m=ChinaRailOffline.manifest,let c=ChinaRailOffline.catalog else{throw DataError.invalid("缺窗口或随包目录")}
        let mgr=ChinaRailPackStore.shared,root=mgr.root
        try check(root.deletingLastPathComponent().standardizedFileURL.path==directory.standardizedFileURL.path,"测试必须使用独立数据目录")
        try check((await mgr.installed()).cells.isEmpty,"应从未安装细轨的状态开始")
        store.openNationalOfflineMap();await store.prepareOfflinePacks()
        try await wait{store.activeLines.contains{$0.tags["atlas:offlineID"]=="甘泉线"}}
        store.searchText="甘其毛都"
        guard let station=store.results.first(where:{$0.id=="cn-node:4072951317"}) else{throw DataError.invalid("原搜索框未命中甘其毛都铁路站")}
        store.select(station)
        let hits=ChinaRailOffline.members(station.name,at:station.coordinate)
        try check(hits.map(\.id)==["甘泉线"],"车站反向归属错误")
        try check(!ChinaRailOffline.members("甘泉",at:Coordinate(36.26085,109.34722)).contains{$0.name=="甘泉线"},"近名错站")
        guard let track=store.activeLines.first(where:{$0.tags["atlas:offlineID"]=="甘泉线"})else{throw DataError.invalid("缺少图上轨道")}
        let start=Date();store.select(RailwayMapStore.item(track))
        try await wait{store.lineFocus?.offlineDrawing != nil}
        let ms=Int(Date().timeIntervalSince(start)*1000)
        try check(store.lineFocus?.offlineDrawing?.stops.last?.osm==4072951317 &&
                  store.lineFocus?.offlineDrawing?.connections.first?.osm==4071020924 && store.stationBoardPins.count==20,"点轨道后的站表或接轨站不符")
        try check((store.lineFocus?.paths.count ?? 0)>0 && store.visibleStations.contains{$0.name=="甘其毛都"},"地图未公布甘其毛都标记")
        if let pane=store.lineFocus?.offlineDrawing{try check(pane.stops[17].name=="特默特","甘其毛都前站不符")}
        try await Task.sleep(for:.milliseconds(400))
        let capture=try await OnlineUIValidation.capture("甘泉线-原生全览",directory:directory,window:window)
        let fileReader:@Sendable(URL)async throws->Data={url in try Data(contentsOf:web.appendingPathComponent(String(url.path.dropFirst("/railway-atlas/".count))))}
        try await mgr.install("plateau",manifest:m,fetch:fileReader){_,_ in}
        let before=await mgr.installed()
        do{
            try await mgr.install("north",manifest:m,fetch:{_ in Data([0])}){_,_ in}
            throw DataError.invalid("损坏分片被接受")
        }catch{try check(error.localizedDescription.contains("SHA-256"),"应因哈希失败")}
        try check((await mgr.installed()).cells==before.cells,"失败安装覆盖了旧地区")
        guard let sample=m.cells.first(where:{$0.value.region=="north"}) else{throw DataError.invalid("测试缺北部分片")}
        for invalid in ["not JSON","[[1,\"\",\"\",\"\",\"\",0,0,1,1,\"~~\"]]"]{
            let raw=Data(invalid.utf8)
            let cell=ChinaRailOffline.Cell(path:sample.value.path,bytes:raw.count,sha256:SHA256.hash(data:raw).map{String(format:"%02x",$0)}.joined(),region:"north")
            let bad=ChinaRailOffline.Manifest(schema:m.schema,zoom:m.zoom,extent:m.extent,version:"qa",cells:[sample.key:cell],regions:["north":"北部"],revision:m.revision)
            do{try await mgr.install("north",manifest:bad,fetch:{_ in raw}){_,_ in};throw DataError.invalid("误收损坏的数据")}
            catch{try check(error.localizedDescription.contains("分片格式无效"),"应因数据格式失败")}
            try check((await mgr.installed()).cells==before.cells,"格式错误覆盖了旧地区")
        }
        // A new catalog plus one changed grid. Other regions remain uninstalled.
        try ChinaRailOffline.validateDirectory(ChinaRailOffline.bundledFolder,manifest:m)
        try m.validate(after:m)
        guard let selected=before.cells.keys.sorted().first,let prior=m.cells[selected],let assets=m.baseFiles,
              let revision=m.revision else{throw DataError.invalid("缺少更新测试所需的分片")}
        let version="cn1-00000000000002"
        let oldDirectory=ChinaRailOffline.bundledFolder
        let catalogBytes=try Data(contentsOf:oldDirectory.appendingPathComponent("catalog.json"))
        let indexData=Data(String(decoding:catalogBytes,as:UTF8.self).replacingOccurrences(of:m.version,with:version).utf8)
        var newAssets=assets
        newAssets["catalog.json"] = .init(bytes:indexData.count,sha256:SHA256.hash(data:indexData).map{String(format:"%02x",$0)}.joined())
        let bytes=try Data(contentsOf:web.appendingPathComponent(prior.path))+Data("\n".utf8)
        let hash=SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
        let leaf=selected.replacingOccurrences(of:"/",with:"-")+"-"+String(hash.prefix(14))+".json"
        var newCells=m.cells
        newCells[selected] = .init(path:"data/rail/offline-detail/"+leaf,bytes:bytes.count,sha256:hash,region:prior.region)
        let edition=ChinaRailOffline.Manifest(schema:1,zoom:7,extent:262144,version:version,cells:newCells,regions:m.regions,
            revision:revision+1,geometryDate:m.geometryDate,baseFiles:newAssets)
        let raw=try JSONEncoder().encode(edition)
        let testRoot=directory.appendingPathComponent("update-only")
        let updateStore=ChinaRailPackStore(root:testRoot)
        let empty=try await updateStore.sync(apply:false,current:m,fetch:{ url,_ in
            guard url.lastPathComponent=="packs.json" else{throw DataError.invalid("检查时不应下载分片")}
            return raw
        })
        try check(empty.files==1 && empty.grids==0,"空安装擅自选中全国")
        try await updateStore.install("plateau",manifest:m,fetch:fileReader){_,_ in}
        let preview=try await updateStore.sync(apply:false,current:m,fetch:{ _,_ in raw })
        try check(preview.files==1 && preview.grids==1 && preview.bytes==indexData.count+bytes.count,"增量大小不符")
        let transport:@Sendable(URL,Int)async throws->Data={url,_ in
            switch url.lastPathComponent {
            case "packs.json":return raw
            case "catalog.json":return indexData
            case leaf:return bytes
            default:throw DataError.invalid("重复下载未变化的文件")
            }
        }
        do{
            _=try await updateStore.sync(apply:true,current:m,fetch:{url,limit in
                if url.lastPathComponent==leaf{return Data("bad".utf8)}
                return try await transport(url,limit)
            })
            throw DataError.invalid("误收损坏更新")
        }catch{try check(error.localizedDescription.contains("校验失败"),"损坏分片应拒绝")}
        try check((await updateStore.installed()).cells==before.cells,"错误更新覆盖原版")
        let applied=try await updateStore.sync(apply:true,current:m,fetch:transport)
        let reopenedStore=ChinaRailPackStore(root:testRoot)
        let updated=await reopenedStore.installed()
        let folder=ChinaRailOffline.selectedFolder(in:testRoot,bundled:oldDirectory)
        try check(applied.reopen && folder != oldDirectory && updated.cells.count==before.cells.count &&
                  updated.cells[selected]==hash && updated.regions.keys.sorted()==["plateau"],"重开后未找到新版或误装其他地区")
        let noChange=try await reopenedStore.sync(apply:true,current:edition,folder:folder,fetch:transport)
        try check(!noChange.changed && noChange.bytes==0,"未发生变化时重复下载")
        let oldData=try JSONEncoder().encode(m)
        do{
            _=try await reopenedStore.sync(apply:true,current:edition,folder:folder,fetch:{_,_ in oldData})
            throw DataError.invalid("错误降级")
        }catch{try check(error.localizedDescription.contains("未降级"),"未拦截回退")}
        try check((await reopenedStore.installed()).cells==updated.cells,"降级破坏了已用版本")
        try Data("invalid".utf8).write(to:testRoot.appendingPathComponent(hash+".json"))
        let repaired=try await reopenedStore.sync(apply:true,current:edition,folder:folder,fetch:transport)
        try check(repaired.grids==1 && repaired.files==0,"应单独修复一个损坏网格")
        try Data("damaged".utf8).write(to:folder.appendingPathComponent("catalog.json"))
        let fallback=ChinaRailOffline.selectedFolder(in:testRoot,bundled:oldDirectory)
        try check(fallback==oldDirectory,"损坏基础包未回退")
        let fixed=try await reopenedStore.sync(apply:true,current:m,folder:oldDirectory,fetch:transport)
        try check(fixed.reopen && ChinaRailOffline.selectedFolder(in:testRoot,bundled:oldDirectory) != oldDirectory,"未能恢复损坏的目录")
        let suite="atlas.sync-test."+UUID().uuidString
        guard let defaults=UserDefaults(suiteName:suite) else{throw DataError.invalid("未能建立隔离设置")}
        defer{defaults.removePersistentDomain(forName:suite)}
        let key=RailwayMapStore.railAutoKey,now=Date()
        try check(!RailwayMapStore.due(key,defaults:defaults),"自动更新不应默认开启")
        defaults.set(true,forKey:key)
        try check(RailwayMapStore.due(key,defaults:defaults),"首次检查被跳过")
        defaults.set(now.timeIntervalSince1970,forKey:key+".attempt")
        try check(!RailwayMapStore.due(key,defaults:defaults) && RailwayMapStore.due(key,now:now.addingTimeInterval(901),defaults:defaults),"失败退避时间错误")
        defaults.set(now.timeIntervalSince1970,forKey:key+".last")
        try check(!RailwayMapStore.due(key,now:now.addingTimeInterval(86399),defaults:defaults) &&
            RailwayMapStore.due(key,now:now.addingTimeInterval(86401),defaults:defaults),"成功后应隔天检查")
        try Data("empty, region delta, invalid payload, reopen, no-change, downgrade, cell repair, catalog repair, daily scheduling and backoff passed".utf8)
            .write(to:directory.appendingPathComponent("sync-check.txt"))
        try await mgr.install("all",manifest:m,fetch:fileReader){_,_ in}
        await store.reloadOfflineInstallState();store.select(station)
        try await wait{store.visibleLines.contains{$0.id.hasPrefix("way/") && $0.name=="甘泉线"}}
        let reopen=ChinaRailPackStore(root:root);let reopened=await reopen.installed()
        let lines=try await reopen.visible(MapBounds(south:42.34,west:107.59,north:42.40,east:107.67),installed:reopened,zoom:15)
        try check(reopened.cells.count==m.cells.count && lines.contains{$0.name=="甘泉线"},"重开后不能读本地细轨")
        let report:[String:Any]=["version":c.version,"source":"bundled files; file transport substitutes only the remote shard bytes",
            "entry":"native search → station membership; map line-selection handler → station table and visible markers",
            "overviewMs":ms,"sourcedStops":19,"connection":1,"detailCells":reopened.cells.count,
            "fineWaysNearTerminal":lines.count,"checksumFailureKeptInstalled":true,"malformedContentKeptInstalled":true,"windowCapture":String(describing:capture)]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("cnrail.json"))
    }
}
#endif
