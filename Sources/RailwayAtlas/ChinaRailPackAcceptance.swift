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
        let mgr=ChinaRailPackStore.shared,root=await mgr.root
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
            let bad=ChinaRailOffline.Manifest(schema:m.schema,zoom:m.zoom,extent:m.extent,version:"qa",cells:[sample.key:cell],regions:["north":"北部"])
            do{try await mgr.install("north",manifest:bad,fetch:{_ in raw}){_,_ in};throw DataError.invalid("误收损坏的数据")}
            catch{try check(error.localizedDescription.contains("分片格式无效"),"应因数据格式失败")}
            try check((await mgr.installed()).cells==before.cells,"格式错误覆盖了旧地区")
        }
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
