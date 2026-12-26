import CryptoKit
import Foundation
import JavaScriptCore
import RailwayCore
import SwiftUI

// The station index is small. The track file is checked and decoded off the
// main actor only when a traveller chooses a particular section.
private final class CorridorScript {
    let root = MapContextFiles.directory.appendingPathComponent("major/corridors")
    let js: JSContext
    private let store: JSValue
    private var tracks = [String:JSValue]()
    private(set) var snapshot = ""
    var api: JSValue { store.forProperty("api") }

    init() throws {
        guard let context = JSContext() else { throw DataError.invalid("国际列车组件不可用") }
        js = context
        let script = try String(contentsOf: root.appendingPathComponent("engine.js"), encoding: .utf8)
        let source = try String(contentsOf: root.appendingPathComponent("catalog.json"), encoding: .utf8)
        let extra = "[]"
        context.evaluateScript(script)
        context.evaluateScript(try String(contentsOf:root.appendingPathComponent("dates.js"),encoding:.utf8))
        guard context.exception == nil,
              let value=context.objectForKeyedSubscript("CorridorDates")?.invokeMethod("nativeStore",withArguments:[source,extra]),
              !value.isUndefined,context.exception == nil else{
            throw DataError.invalid("国际列车时刻资料不完整")
        }
        store=value
        try restore("[]")
    }

    func restore(_ text:String) throws {
        guard snapshot != text else{return}
        snapshot=try decode(store.invokeMethod("restore",withArguments:[text]))
    }

    func add(_ text:String,train:String,station:String,date:String)throws {
        snapshot=try decode(store.invokeMethod("add",withArguments:[text,train,station,date]))
    }

    func request(train:String,station:String,date:String,checked:String,replies:[String])throws -> CorridorRequest {
        try decode(store.invokeMethod("request",withArguments:[train,station,date,checked,replies]))
    }

    func decode<T: Decodable>(_ value: JSValue?) throws -> T {
        defer { js.exception = nil }
        guard let value, !value.isUndefined, !value.isNull, js.exception == nil,
              let raw = js.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [value])?.toString(),
              js.exception == nil else {
            throw DataError.invalid(js.exception?.toString() ?? "无法读取这份国际列车资料")
        }
        return try JSONDecoder().decode(T.self, from: Data(raw.utf8))
    }

    func build(_ row: CorridorRow, last: Int) throws -> (RailTimetable, RailTrackJourney) {
        let line=row.line
        guard let entry=api.forProperty("trackFiles")?.forProperty(line),!entry.isUndefined,
              let digest=entry.forProperty("sha256")?.toString(),digest.count==64,
              line.range(of:"^[a-z]+$",options:.regularExpression) != nil else{
            throw DataError.invalid("没有对应的参考轨道")
        }
        if tracks[line] == nil {
            let file="tracks/"+line+"-"+String(digest.prefix(16))+".json"
            let bytes = try Data(contentsOf: root.appendingPathComponent(file), options: .mappedIfSafe)
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard hash == digest, bytes.count == Int(entry.forProperty("bytes").toInt32()),
                  let text = String(data: bytes, encoding: .utf8),
                  let parsed = js.objectForKeyedSubscript("JSON")?.invokeMethod("parse", withArguments: [text]),
                  js.exception == nil, !parsed.isUndefined else {
                js.exception = nil
                throw DataError.invalid("参考轨道与站牌版本不一致")
            }
            tracks[line] = parsed
        }
        guard let tracks=tracks[line], row.calls.indices.contains(row.index), !row.terminal else {
            throw DataError.invalid("该站没有后续乘车区间")
        }
        struct Journey: Decodable {
            struct Stop: Decodable {
                let name: String
                let arrival, departure: Int?
                let coordinate: [Double]
            }
            let id, train, serviceDate, timeZone: String
            let stops: [Stop]
            let legs: [[[Double]]]
            let source: RailEvidence
        }
        let args: [Any] = [tracks, row.id, row.calls[row.index].key, row.date, row.index, last]
        let value: Journey = try decode(api.invokeMethod("journey", withArguments: args))
        func point(_ numbers: [Double]) throws -> Coordinate {
            guard numbers.count == 2 else { throw DataError.invalid("国际列车轨道坐标不完整") }
            let p = Coordinate(numbers[0], numbers[1])
            guard p.isValid else { throw DataError.invalid("国际列车轨道坐标越界") }
            return p
        }
        let calls = try value.stops.map {
            RailTimetable.Stop($0.name, arrival: $0.arrival, departure: $0.departure,
                               coordinate: try point($0.coordinate))
        }
        let timetable = RailTimetable(id: value.id, train: value.train, serviceDate: value.serviceDate,
                                      timeZone: value.timeZone, source: value.source, stops: calls)
        let journey = RailTrackJourney(id: value.id, train: value.train, serviceDate: value.serviceDate,
                                      stations: calls.map(\.station), legs: try value.legs.map { try $0.map(point) },
                                      source: value.source)
        try timetable.validate()
        try journey.validate(for: timetable)
        return (timetable, journey)
    }
}

struct CorridorCall: Decodable, Sendable {
    let key, name, local, zone, arrival, departure: String
    func label(_ value: String, on day: String) -> String {
        value.hasPrefix(day) ? String(value.suffix(5)) : String(value.dropFirst(5))
    }
}
struct CorridorRow: Decodable, Identifiable, Sendable {
    let id, train, day, date, when, clock, head, to, beyond, url, line, checked: String
    let carrier: String
    let index, remaining: Int
    let terminal: Bool
    let calls: [CorridorCall]
    enum CodingKeys: String, CodingKey {
        case id, train, day, date, when, clock, head, to, beyond, url, line, checked, index, remaining, terminal, calls
        case carrier = "operator"
    }
}
struct CorridorBoard: Decodable {
    let name, english, station, country, zone: String
    let rows: [CorridorRow]
    let dates: [String]
}
struct CorridorEntry: Decodable, Identifiable {
    let id, train, head, to, countries, fromKey, day, beyond: String
    let codes, days: [String]
    var detail:String {
        let prefix = beyond.isEmpty ? "" : "区间示例 · "
        let count = days.count > 3 ? String(days.count)+" 个日期" : days.map { String($0.suffix(5)) }.joined(separator:"、")
        return prefix + countries + " · " + count
    }
}
struct CorridorPin: Decodable {
    let code, name, english, id, provider, osm: String
    let lat, lon: Double
    func selection(train: String = "", date: String = "") -> RailwaySelection {
        let tags = ["railway":"station", "atlas:providerID":id, "atlas:source":provider, "atlas:osm":osm,
                    "atlas:sampleTrain":train, "atlas:sampleDate":date, "name:en":english]
        return RailwaySelection(id: "service/" + id, name: name, subtitle: provider + " · " + english,
                                tags: tags, coordinate: Coordinate(lat,lon))
    }
}

@MainActor
enum CorridorIndex {
    private static var cacheURL: URL {
        let args=CommandLine.arguments
        if let i=args.firstIndex(of:"--ui-smoke"),args.indices.contains(i+1){
            return URL(fileURLWithPath:args[i+1],isDirectory:true).appendingPathComponent("dates-test.json")
        }
        return FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("app.railwayatlas/verified-corridor-days-v1.json")
    }
    private static let script: CorridorScript? = {
        guard let s=try? CorridorScript() else{return nil}
        if let data=try? Data(contentsOf:cacheURL,options:.mappedIfSafe),data.count<256000,
           let text=String(data:data,encoding:.utf8){try? s.restore(text)}
        return s
    }()
    static var snapshot: String { script?.snapshot ?? "[]" }
    @discardableResult static func add(_ record:String,train:String,station:String,date:String)throws->Bool{
        guard let script else {throw DataError.invalid("国际列车暂不可用")}
        try script.add(record,train:train,station:station,date:date)
        do{
            try FileManager.default.createDirectory(at:cacheURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(script.snapshot.utf8).write(to:cacheURL,options:.atomic)
            return true
        }catch{return false}
    }
    static let pins: [CorridorPin] = (try? script?.decode(script?.api.forProperty("pins"))) ?? []
    static var entries: [CorridorEntry] { (try? script?.decode(script?.api.forProperty("entries"))) ?? [] }
    static let countries: [String:String] = (try? script?.decode(script?.api.forProperty("countries"))) ?? [:]
    static func find(_ text: String) -> [RailwaySelection] {
        guard !text.isEmpty, let script else { return [] }
        let pins: [CorridorPin] = (try? script.decode(script.api.invokeMethod("search", withArguments:[text]))) ?? []
        return pins.map { $0.selection() }
    }
    static func match(_ id: String, _ text: String) -> Bool {
        text.isEmpty || script?.api.invokeMethod("match", withArguments:[id,text])?.toBool() == true
    }
    static func board(_ item: RailwaySelection) -> CorridorBoard? {
        let pos = item.coordinate
        guard (36...61).contains(pos.latitude), (26...79).contains(pos.longitude),
              let script else { return nil }
        let input: [String:Any] = ["lat":pos.latitude,"lon":pos.longitude,"name":item.name,
            "mode":item.tags["station"] ?? item.tags["railway"] ?? "","id":item.osmReference ?? "",
            "pid":item.tags["atlas:providerID"] ?? "",
            "alias":["name","name:en","name:zh","local_name"].compactMap { item.tags[$0] }]
        guard let id=script.api.invokeMethod("identify", withArguments:[input])?.toString(),!id.isEmpty else{return nil}
        return try? script.decode(script.api.invokeMethod("board", withArguments:[id]))
    }
}

actor CorridorPlayer {
    static let shared = CorridorPlayer()
    private var reader: CorridorScript?
    private func engine()throws -> CorridorScript {
        if let reader{return reader}
        let next=try CorridorScript()
        reader=next
        return next
    }
    func section(_ row: CorridorRow, end: Int) async throws -> (RailTimetable, RailTrackJourney) {
        let saved=await CorridorIndex.snapshot
        try Task.checkCancellation()
        let reader=try engine()
        try reader.restore(saved)
        return try reader.build(row,last:end)
    }
    func fetch(train:String,station:String,date:String)async throws -> String {
        let now=Date().addingTimeInterval(5*3600)
        let stamp=String(now.ISO8601Format().prefix(10))
        var replies=[String]()
        for i in 0...7 {
            try Task.checkCancellation()
            let next=try engine().request(train:train,station:station,date:date,checked:stamp,replies:replies)
            if let value=next.result{return value}
            if i==7{break}
            replies.append(try await next.read())
        }
        throw DataError.invalid("未能核对完整的到发时刻")
    }
}

// Keep route identity and operational controls separate. The background is
// drawn at the container's width, independent of platform asset catalogs.
private struct CorridorBanner: View {
    let title: String
    let caption: String
    var expanded: Bool? = nil

    var body: some View {
        HStack(alignment:.top,spacing:10) {
            VStack(alignment:.leading,spacing:6) {
                Label(title,systemImage:"tram.fill").atlasFont(.headline)
                Text(caption).atlasFont(.caption).foregroundStyle(Color.white.opacity(0.87))
                    .fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            if let expanded {
                Image(systemName:expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.bold)).padding(7).background(.white.opacity(0.14),in:Circle())
            }
        }
        .foregroundStyle(.white).padding(.horizontal,15).padding(.top,15).padding(.bottom,37)
        .background {
            ZStack {
                LinearGradient(colors:[Color(red:0.04,green:0.19,blue:0.24),Color(red:0.09,green:0.35,blue:0.37)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
                Canvas { c,size in
                    let w=size.width, h=size.height
                    func fill(_ points:[CGPoint],_ color:Color) {
                        var path=Path()
                        path.addLines(points);path.closeSubpath()
                        c.fill(path,with:.color(color))
                    }
                    c.fill(Path(ellipseIn:CGRect(x:w-64,y:h-49,width:32,height:32)),with:.color(Color(red:1,green:0.71,blue:0.42)))
                    fill([.init(x:0,y:h),.init(x:w*0.45,y:h-11),.init(x:w*0.65,y:h-34),
                          .init(x:w*0.77,y:h-22),.init(x:w-21,y:h-41),.init(x:w,y:h-28),
                          .init(x:w,y:h)],Color(red:0.34,green:0.57,blue:0.56))
                    let navy=Color(red:0.04,green:0.16,blue:0.21)
                    fill([.init(x:0,y:h-21),.init(x:w*0.40,y:h-11),.init(x:w*0.62,y:h-5),
                          .init(x:w,y:h-35),.init(x:w,y:h),.init(x:0,y:h)],navy)
                    c.fill(Path(CGRect(x:0,y:h-15,width:w,height:2)),with:.color(navy))
                    for i in 0..<4 {
                        let x=w*0.52+CGFloat(i-2)*30
                        c.fill(Path(roundedRect:CGRect(x:x,y:h-21,width:29,height:5),cornerRadius:1.5),
                               with:.color(Color(red:1,green:0.86,blue:0.66)))
                        for j in 0..<5 {
                            c.fill(Path(CGRect(x:x+3+CGFloat(j)*5,y:h-20,width:3,height:2)),with:.color(navy))
                        }
                    }
                }.accessibilityHidden(true)
            }
        }.clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
    }
}

@MainActor
struct CorridorPicker: View {
    @EnvironmentObject private var map: RailwayMapStore
    @State private var country = ""
    @State private var query = ""
    @State private var expanded = false
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Button { expanded.toggle() } label: {
                CorridorBanner(title:"国际列车 · 选线旅行",caption:"6 个国家   ·   10 条线路   ·   31 个车次",expanded:expanded)
            }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("沿线国家", selection:$country) {
                        Text("全部国家").tag("")
                        ForEach(CorridorIndex.countries.keys.sorted(), id:\.self) { key in
                            Text(CorridorIndex.countries[key] ?? key).tag(key)
                        }
                    }
                    TextField("车次、站名或线路",text:$query).textFieldStyle(.roundedBorder)
                    let rows = CorridorIndex.entries.filter {
                        (country.isEmpty || $0.codes.contains(country)) && CorridorIndex.match($0.id,query)
                    }
                    if rows.isEmpty { Text("未收录匹配的车次。").font(.caption) }
                    ForEach(rows) { row in
                        Button {
                            guard let p = CorridorIndex.pins.first(where: { $0.code == row.fromKey }) else { return }
                            map.select(p.selection(train:row.train,date:row.day))
                        } label: {
                            HStack(alignment:.firstTextBaseline,spacing:10) {
                                Text(row.train).atlasFont(.headline).foregroundStyle(Color.railwayAccent)
                                    .fixedSize().monospacedDigit()
                                VStack(alignment:.leading,spacing:5) {
                                    Text(row.head+" → "+row.to).atlasFont(.subheadline.weight(.semibold))
                                    Text(row.detail).atlasFont(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical,6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }.padding(.top,6)
            }
        }.accessibilityIdentifier("international-corridors")
    }
}

@MainActor
struct CorridorStationView: View {
    @EnvironmentObject private var map: RailwayMapStore
    let item: RailwaySelection
    @State private var board: CorridorBoard?
    @State private var day = ""
    @State private var query = ""
    @State private var task: Task<Void,Never>?
    @State private var status = ""
    @State private var busy = ""
    @State private var request = UUID()
    @State private var actionTag = ""
    @State private var checking = false
    @State private var checkTrain = ""
    @State private var checkDate = Date()
    @State private var expanded = false
    private var identity:String { [item.id,item.tags["atlas:sampleTrain"] ?? "",item.tags["atlas:sampleDate"] ?? ""].joined(separator:"|") }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            if let b=board {
                VStack(alignment:.leading,spacing:12) {
                    CorridorBanner(title:"国际列车",caption:b.english+"  ·  "+b.country+"  ·  "+b.zone)
                    Picker("上车日期",selection:$day) {
                        ForEach(b.dates,id:\.self){ Text($0).tag($0) }
                    }.pickerStyle(.menu)
                    TextField("车次或目的地",text:$query).textFieldStyle(.roundedBorder)
                    if !status.isEmpty {Text(status).font(.caption).fixedSize(horizontal:false,vertical:true)}
                    let rows=b.rows.filter { $0.date==day && CorridorIndex.match($0.id,query) }
                    if rows.isEmpty { Text("此快照没有匹配车次，可换日期或清除筛选。").font(.caption) }
                    ForEach(rows) { row in
                        Divider()
                        CorridorDeparture(row:row,working:busy==row.id) { end in
                            play(row,end:end)
                        } jump: { call in
                            guard let pin=CorridorIndex.pins.first(where:{$0.code==call.key}) else { return }
                            let stamp=call.departure.isEmpty ? call.arrival : call.departure
                            map.select(pin.selection(train:row.train,date:String(stamp.prefix(10))))
                        }
                    }
                    Divider()
                    dateLookup(b)
                    Text("按上车站时钟模拟 · 哈铁计划与 OSM 参考轨道，非实时定位")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(12).background(.secondary.opacity(0.055),in:RoundedRectangle(cornerRadius:19))
            }
        }
        .onChange(of:day) { _,_ in if actionTag != day+query {cancel();prepare()} }
        .onChange(of:query) { _,_ in if actionTag != day+query {cancel();prepare()} }
        .onChange(of:map.mapMode){ _,mode in if mode != .apple { cancel() } }
        .onDisappear { cancel() }
        .task(id:identity) {
            cancel()
            board=CorridorIndex.board(item)
            guard let b=board else{return}
            let hint=item.tags["atlas:sampleDate"] ?? ""
            day=b.dates.contains(hint) ? hint : (b.rows.first(where:{!$0.terminal})?.date ?? b.dates.first ?? "")
            query=item.tags["atlas:sampleTrain"] ?? ""
            expanded=false;prepare()
        }
    }

    private func cancel() {
        task?.cancel();request=UUID();busy="";status="";checking=false;actionTag=""
    }
    private func prepare(){
        guard let board else{return}
        let available=board.rows.filter{!$0.terminal}
        let matching=available.first{$0.date==day && CorridorIndex.match($0.id,query)}
        checkTrain=(matching ?? available.first)?.train ?? ""
        if let stamp=try? Date(day+"T12:00:00Z",strategy:.iso8601){checkDate=stamp}
    }
    @ViewBuilder private func dateLookup(_ b:CorridorBoard)->some View {
        let options=Dictionary(grouping:b.rows.filter{!$0.terminal},by:\.train).compactMap{$0.value.first}.sorted{$0.train<$1.train}
        if !options.isEmpty && options.contains(where:{$0.train==checkTrain}) {
            DisclosureGroup("查其他上车日期",isExpanded:Binding(get:{expanded},set:{expanded=$0;if !$0{cancel()}})){
                VStack(alignment:.leading,spacing:6){
                    Picker("车次",selection:Binding(get:{checkTrain},set:{cancel();checkTrain=$0})){
                        ForEach(options){entry in Text(entry.train+" → "+entry.to).tag(entry.train)}
                    }.pickerStyle(.menu)
                    DatePicker("本站上车日",selection:Binding(get:{checkDate},set:{cancel();checkDate=$0}),
                               displayedComponents:.date)
                        .environment(\.timeZone,TimeZone(secondsFromGMT:0)!)
                        .environment(\.calendar,Calendar(identifier:.gregorian))
                    Text(map.mapMode == .apple ? "只向哈铁查询公开站码、车次和日期时刻。" : "当前只用本机资料，可在上方选已保存的日期。").font(.caption).foregroundStyle(.secondary)
                    Button(checking ? "取消查询" : "查哈铁计划"){
                        if checking{cancel()}else{lookup(b)}
                    }.buttonStyle(.bordered).disabled(map.mapMode != .apple).accessibilityIdentifier("corridor-check-date")
                }.padding(.top,5)
            }.font(.subheadline)
        }
    }
    private func lookup(_ b:CorridorBoard){
        guard map.mapMode == .apple else{return}
        cancel()
        let token=request,selected=item.id,train=checkTrain,wanted=String(checkDate.ISO8601Format().prefix(10))
        checking=true;status="正在核对始发、经停和到站时刻…"
        task=Task {
            defer{if token==request{checking=false}}
            do{
                let value=try await CorridorPlayer.shared.fetch(train:train,station:b.station,date:wanted)
                try Task.checkCancellation()
                guard token==request,map.selection?.id==selected,map.mapMode == .apple else{return}
                let stored=try CorridorIndex.add(value,train:train,station:b.station,date:wanted)
                guard let new=CorridorIndex.board(item),
                      new.rows.contains(where:{$0.date==wanted && $0.train==train && !$0.terminal}) else{
                    throw DataError.invalid("上车日期不符")
                }
                board=new;actionTag=wanted+train;day=wanted;query=train
                status="已核对 "+train+" · "+wanted+(stored ? "" : " · 本机缓存不可用，仅本次有效")
            }catch{
                guard token==request,!Task.isCancelled else{return}
                let known=b.rows.contains{$0.date==wanted && $0.train==train && !$0.terminal}
                if known {actionTag=wanted+train;day=wanted;query=train}
                let reason=(error as? DataError)?.localizedDescription ?? "无法连接哈铁站牌。"
                status=reason+(known ? " 已显示保存的当天计划。" : " 已保留上一次选择。")
            }
        }
    }
    private func play(_ row:CorridorRow,end:Int) {
        cancel()
        let token=request, selected=item.id
        busy=row.id
        task=Task {
            defer { if token==request {busy=""} }
            do {
                let (table,route)=try await CorridorPlayer.shared.section(row,end:end)
                try Task.checkCancellation()
                guard token==request, map.selection?.id==selected, day==row.date else{return}
                try map.journeyPlayer.start(table,route:route)
                status="已开始 \(row.train) · 上车站时钟 \(row.clock)"
                map.message=status;map.isError=false
                #if os(iOS)
                map.panelVisible=false
                #endif
            }catch {
                guard token==request && !Task.isCancelled else{return}
                status=error.localizedDescription
            }
        }
    }
}

@MainActor
private struct CorridorDeparture:View {
    let row:CorridorRow
    let working:Bool
    let play:(Int)->Void
    let jump:(CorridorCall)->Void
    @State private var endpoint:Int?
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                Text(row.when).atlasFont(.title2.weight(.semibold)).monospacedDigit()
                Text(row.train).atlasFont(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.railwayAccent).padding(.horizontal,8).padding(.vertical,4)
                    .background(Color.railwayAccent.opacity(0.11),in:Capsule())
                Spacer(minLength:0)
                Text(row.terminal ? (row.beyond.isEmpty ? "到达" : "区间止点") : (row.beyond.isEmpty ? "计划" : "区间示例"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(row.terminal ? "从"+row.head+"到达" : (row.beyond.isEmpty ? "往"+row.to : "本段至"+row.to+" · 原车往"+row.beyond))
                .atlasFont(.headline).fixedSize(horizontal:false,vertical:true)
            DisclosureGroup("\(row.calls.count) 站 · 经停时刻与来源") {
                ForEach(row.calls.indices,id:\.self) { i in
                    let c=row.calls[i]
                    Button {jump(c)} label: {
                        VStack(alignment:.leading,spacing:2){
                            Text(c.name).font(.caption.weight(i==row.index ? .bold : .regular))
                            Text([c.arrival.isEmpty ? "" : c.label(c.arrival,on:row.day)+" 到",
                                  c.departure.isEmpty ? "" : c.label(c.departure,on:row.day)+" 开",
                                  row.train=="317Щ" ? c.zone : ""].filter{!$0.isEmpty}.joined(separator:"  "))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.plain)
                }
                if !row.carrier.isEmpty {Text(row.carrier).font(.caption).foregroundStyle(.secondary)}
                Text(row.day+" 始发 · "+row.checked+" 核对").font(.caption).foregroundStyle(.secondary)
                if let url=URL(string:row.url){ Link("查哈铁始发站原表",destination:url).font(.caption) }
            }.font(.caption)
            if !row.terminal {
                let last=endpoint ?? (row.calls.count-1)
                Picker("下车站",selection:Binding(get:{last},set:{endpoint=$0})) {
                    ForEach(Array((row.index+1)..<row.calls.count),id:\.self) { i in
                        let c=row.calls[i]
                        Text(c.name+" · "+c.label(c.arrival,on:row.date)).tag(i)
                    }
                }.pickerStyle(.menu).disabled(working)
                Button { play(last) } label: {
                    Label(working ? "正在校验轨道…" : "从本站开始沿线旅行",systemImage:"play.fill")
                        .atlasFont(.headline).foregroundStyle(.white)
                        .frame(maxWidth:.infinity,minHeight:42)
                        .background(Color(red:0.02,green:0.40,blue:0.38),in:RoundedRectangle(cornerRadius:12,style:.continuous))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(working).accessibilityIdentifier("corridor-start-"+row.train)
                if row.train=="317Щ" {
                    Text("站牌在土西铁路站改为 UTC+5，奥伦堡起为 UTC+3。播放统一用上车站时钟。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }else{
                Button("去始发站查看这趟车"){jump(row.calls[0])}.buttonStyle(.bordered)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
}
