import CoreText
import SwiftUI

enum PaperCatalog {
    typealias Loops = [[[Double]]]
    static func load<T: Decodable>(_ name: String, fallback: T) -> T {
        var url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Resources")
            ?? Bundle.main.url(forResource: name, withExtension: "json")
        #if SWIFT_PACKAGE
        if url == nil { url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources") }
        #endif
        guard let url, let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
        return result
    }
    static let seats: [[String]] = load("ticket-seats", fallback: [])
    static let codes: [String:String] = load("ticket-seat-codes", fallback: [:])
    static let digits: [String: [String: Loops]] = load("ticket-digits", fallback: [:])
    static let printStationCodes: [String: [String]] = {
        struct Index: Decodable { let stations: [String: [String]] }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("station-directory/print-station-codes.json"),
              let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return [:] }
        return index.stations
    }()
    static func matches(_ search: String) -> [[String]] {
        let query = search.folding(options: [.caseInsensitive,.widthInsensitive], locale: nil)
            .lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        let words = query.split(whereSeparator: \.isWhitespace)
        let exact = codes[query.uppercased()] ?? query
        func rank(_ entry: [String]) -> Int {
            if entry[1] == exact { return 0 }
            return entry[3].lowercased().split(separator:" ").contains(Substring(query)) ? 1 : 2
        }
        return seats.filter { entry in
            let haystack = [entry[0],entry[1],entry[3]].joined(separator: " ").lowercased()
            return entry[1] == exact || words.allSatisfy { haystack.contains($0) }
        }.sorted { rank($0)<rank($1) }
    }
    static func places(_ name: String) -> [String] {
        let type = seats.first { $0[1] == name }?[2] ?? "number"
        func numbers(_ count: Int, _ width: Int = 2) -> [String] { (1...count).map { String(format:"%0*d",width,$0) } }
        let places: [String]
        switch type {
        case "standing": return ["无座"]
        case "free": return ["不对号入座"]
        case "two","three":
            let levels = type == "two" ? ["上铺","下铺"] : ["上铺","中铺","下铺"]
            places = numbers(40).flatMap { n in levels.map { n + $0 } }
        case "room","roomBerth":
            places = numbers(24).flatMap { n in type == "room" ? [n+"包厢"] : [n+"包厢",n+"上铺",n+"下铺"] }
        case "compartmentSeat","first","second","business":
            let letters = ["first":"ACDF","second":"ABCDF","business":"ACF"][type] ?? "ABCDF"
            places = numbers(type == "compartmentSeat" ? 16 : 32).flatMap { n in letters.map { n + String($0) } }
        default: places = numbers(128,3)
        }
        return places + ["不对号入座","无座"]
    }
}

struct PaperType: Codable, Equatable {
    static let key = "railway-atlas-paper-type-v1"
    var family = "classic"
    var customFont = ""
    var overrides: [String:PaperCatalog.Loops] = [:]
    static let families = [("classic","经典中宋"),("song","宋体"),("hei","黑体"),("kai","楷体"),
                           ("core","Core Sans DS（本机字体）"),("custom","自填本机字体名称")]
    static func read(_ data: Data) -> Self { (try? JSONDecoder().decode(Self.self,from:data)) ?? Self() }
    func loops(_ group: String, _ digit: String) -> PaperCatalog.Loops {
        overrides[group+digit] ?? PaperCatalog.digits[group]?[digit] ?? []
    }
    func font(_ size: CGFloat) -> Font {
        let names: [String]
        switch family {
        case "hei": names = ["SimHei","PingFangSC-Medium"]
        case "kai": names = ["STKaiti","KaitiSC-Regular"]
        case "core": names = ["CoreSansDS35Regular","Core Sans DS 35 Regular","PingFangSC-Regular"]
        case "custom": names = [customFont]
        case "song": names = ["Songti SC","STSongti-SC-Regular"]
        default: names = ["STZhongsong","Songti SC","STSongti-SC-Regular"]
        }
        for name in names where !name.isEmpty {
            let f = CTFontCreateWithName(name as CFString,size,nil)
            let aliases = [CTFontCopyPostScriptName(f),CTFontCopyFamilyName(f),CTFontCopyFullName(f)].map { $0 as String }
            if aliases.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                return .custom(aliases[0],fixedSize:size)
            }
        }
        return .system(size:size,design:family == "hei" || family == "core" ? .default : .serif)
    }
    static func path(_ loops: PaperCatalog.Loops) -> Path {
        Path { path in
            for loop in loops {
                guard let first = loop.first, first.count == 2 else { continue }
                path.move(to:CGPoint(x:first[0],y:first[1]))
                for point in loop.dropFirst() where point.count == 2 { path.addLine(to:CGPoint(x:point[0],y:point[1])) }
                path.closeSubpath()
            }
        }
    }
}

struct PaperTypeSettings: View {
    @AppStorage(PaperType.key) private var saved = Data()
    @State private var group = "body"
    @State private var digit = "0"
    @State private var selected: (Int,Int)?
    @State private var draft: PaperCatalog.Loops?
    private var type: PaperType { .read(saved) }
    private var loops: PaperCatalog.Loops { draft ?? type.loops(group,digit) }
    private func update(_ change: (inout PaperType) -> Void) {
        var edited=type
        change(&edited)
        if let data=try? JSONEncoder().encode(edited) { saved=data }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("铁路明信片 · 纸票字体").font(.headline)
            Picker("票面正文",selection:Binding(get:{type.family},set:{ val in update { $0.family=val } })) {
                ForEach(PaperType.families,id:\.0) { item in Text(item.1).tag(item.0) }
            }
            if type.family == "custom" {
                TextField("本机字体名称",text:Binding(get:{type.customFont},set:{ val in update { $0.customFont=String(val.prefix(80)) } }))
            }
            Picker("字形组",selection:$group) { Text("票面数字").tag("body"); Text("车次数字").tag("train") }
                .pickerStyle(.segmented)
            Picker("编辑数字",selection:$digit) {
                ForEach(0..<10) { n in Text(verbatim:String(n)).tag(String(n)) }
            }.pickerStyle(.menu)
            Canvas { ctx,_ in
                ctx.scaleBy(x:1.5,y:1.5); ctx.translateBy(x:10,y:6)
                ctx.fill(PaperType.path(loops),with:.color(.init(red:0.15,green:0.23,blue:0.28)),style:.init(eoFill:true))
                for (j,loop) in loops.enumerated() {
                    for (i,p) in loop.enumerated() where p.count==2 {
                        let active=selected?.0==j && selected?.1==i
                        let r:Double=active ? 2.2 : 1.2
                        ctx.fill(Path(ellipseIn:.init(x:p[0]-r,y:p[1]-r,width:2*r,height:2*r)),with:.color(active ? .orange : .teal))
                    }
                }
            }.frame(width:150,height:168)
            .background(Color(red:0.96,green:0.96,blue:0.93)).contentShape(Rectangle())
            .accessibilityLabel("拖动数字轮廓上的点")
            .gesture(DragGesture(minimumDistance:0).onChanged { event in
                let x=event.location.x/1.5-10, y=event.location.y/1.5-6
                if draft == nil {
                    let original=type.loops(group,digit)
                    var best=Double.infinity
                    for (j,l) in original.enumerated() {
                        for (i,p) in l.enumerated() where p.count==2 {
                            let distance=hypot(p[0]-x,p[1]-y)
                            if distance<best { best=distance; selected=(j,i) }
                        }
                    }
                    draft=original
                }
                if let (j,i)=selected { draft?[j][i]=[min(80,max(0,x.rounded())),min(100,max(0,y.rounded()))] }
            }.onEnded { _ in
                if let draft { update { $0.overrides[group+digit]=draft } }; draft=nil
            })
            Button("恢复这个数字") { update { $0.overrides.removeValue(forKey:group+digit) }; selected=nil;draft=nil }
            Text("拖动轮廓上的点，只调整所选组的这个数字。").font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of:group) { _,_ in selected=nil; draft=nil }
        .onChange(of:digit) { _,_ in selected=nil; draft=nil }
    }
}

struct PaperInkText: View {
    let text: String
    let size: CGFloat
    let alignment: Alignment
    let colour: Color
    let type: PaperType
    var group = "body"
    var latinFace: String?
    var body: some View {
        Canvas { ctx,box in
            let digits = Set("0123456789")
            let scale = size * 0.76/100
            let font = latinFace.map { Font.custom($0,fixedSize:size) } ?? type.font(size)
            let chars=Array(text)
            let runs=chars.map { ctx.resolve(Text(verbatim:String($0)).font(font).foregroundStyle(colour)) }
            let widths=zip(chars,runs).map { c,r in digits.contains(c) ? scale*80 : r.measure(in:CGSize(width:1000,height:1000)).width }
            let width=widths.reduce(0,+), squeeze=min(1,box.width/max(1,width))
            let left=alignment == .center ? (box.width-width*squeeze)/2 : alignment == .trailing ? box.width-width*squeeze : 0
            ctx.translateBy(x:left,y:0);ctx.scaleBy(x:squeeze,y:1)
            let baseline=box.height/2+size*0.34
            for i in chars.indices {
                let loops = digits.contains(chars[i]) ? type.loops(group,String(chars[i])) : []
                if !loops.isEmpty {
                    var digitContext=ctx
                    digitContext.translateBy(x:0,y:baseline-100*scale);digitContext.scaleBy(x:scale,y:scale)
                    digitContext.fill(PaperType.path(loops),with:.color(colour),style:.init(eoFill:true))
                } else {
                    let reference=runs[i].firstBaseline(in:.init(width:1000,height:1000))
                    ctx.draw(runs[i],at:.init(x:0,y:baseline-reference),anchor:.topLeading)
                }
                ctx.translateBy(x:widths[i],y:0)
            }
        }.accessibilityLabel(text)
    }
}
