import CoreText
import SwiftUI

enum PaperCatalog {
    typealias Loops = [[[Double]]]
    private static func resourceURL(_ name: String, extension ext: String) -> URL? {
        var url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources")
            ?? Bundle.main.url(forResource: name, withExtension: ext)
        #if SWIFT_PACKAGE
        if url == nil { url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources") }
        #endif
        return url
    }
    static let registerTicketFaces: Void = {
        for (name, ext) in [("AtlasTicketSong","otf"),("AtlasTicketHei","otf"),
                            ("RailSpecimenTrain-Regular","ttf"),("RailSpecimenBody-Regular","ttf"),
                            ("RailSpecimenFare-Regular","ttf")] {
            if let url = resourceURL(name, extension: ext) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()
    static let specimenEditor: [String:[String:Loops]] = load("specimen-editor", fallback: [:])
    static func specimenFace(_ field: String, _ char: Character) -> String? {
        switch field {
        case "trainCode" where "0123456789CDGKZ".contains(char): return "RailSpecimenTrain-Regular"
        case "time" where "0123456789:".contains(char): return "RailSpecimenBody-Regular"
        case "seat" where "0123456789ACDF".contains(char): return "RailSpecimenBody-Regular"
        case "year","month","day","coach","fare","fraction","identity":
            return "0123456789".contains(char) ? "RailSpecimenBody-Regular" : nil
        case "fareSign" where "¥￥".contains(char): return "RailSpecimenFare-Regular"
        default: return nil
        }
    }
    static func load<T: Decodable>(_ name: String, fallback: T) -> T {
        guard let url = resourceURL(name, extension: "json"), let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
        return result
    }
    static let seats: [[String]] = load("ticket-seats", fallback: [])
    static let codes: [String:String] = load("ticket-seat-codes", fallback: [:])
    static let digits: [String: [String: Loops]] = load("ticket-digits", fallback: [:])
    struct ServiceLetter: Decodable {
        let loops: Loops
        let scale, baseline, advance, origin: CGFloat
    }
    static let letters: [String:ServiceLetter] = load("ticket-service-letters",fallback:[:])
    struct DigitMetrics: Decodable {
        let scale, baseline: CGFloat
        let advance, origin: [CGFloat]
    }
    struct PrintSettings: Decodable {
        let tracking: [String:CGFloat]
        let serialWidth, seatLetterSize, seatTextSize, seatTextRise: CGFloat
        let families: [String:[String]]
    }
    static let metrics: [String:DigitMetrics] = load("ticket-digit-metrics", fallback: [:])
    static let print = load("ticket-print", fallback: PrintSettings(tracking: [:], serialWidth:1, seatLetterSize:1,
        seatTextSize:0.80, seatTextRise:0.06, families: [:]))
    static let printStationCodes: [String: [String]] = {
        struct Index: Decodable { let stations: [String: [String]] }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("station-directory/print-station-codes.json"),
              let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return [:] }
        return index.stations
    }()
    /// Code → station name, only where one name owns the code (for the printed “××售”).
    static let printStationNames: [String: String] = {
        var names = [String: [String]]()
        for (name, codes) in printStationCodes { for code in codes { names[code, default: []].append(name) } }
        return names.compactMapValues { $0.count == 1 ? $0[0] : nil }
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
        let entry = seats.first { $0[1] == name }
        let type = entry?.first == "卧代座" ? "converted" : (entry?[2] ?? "number")
        func numbers(_ count: Int, _ width: Int = 2) -> [String] { (1...count).map { String(format:"%0*d",width,$0) } }
        let places: [String]
        switch type {
        case "converted":
            places = numbers(40, 3).flatMap { n in "abcdef".map { n + String($0) } }
                + numbers(128, 3)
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
    enum BottomInk: String, Codable, CaseIterable {
        case tall, compact
        var title: String { self == .tall ? "瘦高" : "稍短" }
        var serialSize: CGFloat { self == .tall ? 1.0 : 0.82 }
        var width: CGFloat { self == .tall ? 0.76 : 0.98 }
    }
    static let key = "railway-atlas-paper-type-v1"
    var family = "classic"
    var customFont = ""
    var overrides: [String:PaperCatalog.Loops] = [:]
    var bottomInk: BottomInk?
    static let families = [("classic","按纸票分配（站名黑体，正文中宋）"),("song","宋体"),("hei","黑体"),("kai","楷体"),
                           ("core","Core Sans DS（本机字体）"),("custom","自填本机字体名称")]
    static func read(_ data: Data) -> Self { (try? JSONDecoder().decode(Self.self,from:data)) ?? Self() }
    func loops(_ group: String, _ digit: String) -> PaperCatalog.Loops {
        overrides[group+digit] ?? PaperCatalog.specimenEditor[group]?[digit] ?? PaperCatalog.digits[group]?[digit] ?? []
    }
    func printFont(_ size: CGFloat, role: String = "body") -> CTFont {
        _ = PaperCatalog.registerTicketFaces
        let key: String
        switch role {
        case "station" where family == "classic": key = "station"
        case "station", "body": key = family
        case "train": key = "times"
        default: key = role
        }
        let choices = PaperCatalog.print.families
        let names = key == "custom" ? [customFont] + (choices["classic"] ?? []) : choices[key] ?? []
        for name in names where !name.isEmpty {
            let f = CTFontCreateWithName(name as CFString,size,nil)
            let aliases = [CTFontCopyPostScriptName(f),CTFontCopyFamilyName(f),CTFontCopyFullName(f)].map { $0 as String }
            if aliases.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                return f
            }
        }
        let systemName = ["station","hei","core","punctuation"].contains(key) ? "PingFangSC-Regular" : "STSongti-SC-Regular"
        return CTFontCreateWithName(systemName as CFString,size,nil)
    }
    func font(_ size: CGFloat) -> Font {
        .custom(CTFontCopyPostScriptName(printFont(size)) as String, fixedSize:size)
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
            Picker("下票号字形",selection:Binding(get:{type.bottomInk ?? .tall},set:{ val in update { $0.bottomInk=val } })) {
                ForEach(PaperType.BottomInk.allCases,id:\.self) { Text($0.title).tag($0) }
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

struct PaperSpan {
    var text: String
    var role = "body"
    var factor: CGFloat = 1
    var rise: CGFloat = 0
    var field = ""
    var gap: CGFloat = 0
    init(_ text: String, role: String = "body", factor: CGFloat = 1, rise: CGFloat = 0, field: String = "", gap: CGFloat = 0) {
        self.text = text; self.role = role; self.factor = factor; self.rise = rise; self.field = field; self.gap = gap
    }
    static func unit(_ text: String) -> Self { Self(text, factor:0.59, rise:0.16, gap:0.07) }
    static func seatText(_ text: String, gap: CGFloat = 0) -> Self {
        Self(text, factor: PaperCatalog.print.seatTextSize, rise: PaperCatalog.print.seatTextRise, gap: gap)
    }
}

struct PaperInkText: View {
    let spans: [PaperSpan]
    let size: CGFloat
    let alignment: Alignment
    let colour: Color
    let type: PaperType
    var body: some View {
        Canvas { graphics, box in
            var glyphs: [(CGPoint, CTLine?, CGPath?, CGFloat, CGFloat)] = []
            var width: CGFloat = 0
            for span in spans where !span.text.isEmpty {
                let em = size * span.factor
                let group = span.role == "train" ? "train" : "body"
                let metrics = PaperCatalog.metrics[group]
                let track = (PaperCatalog.print.tracking[span.field] ?? 0) * em
                let font = type.printFont(em, role:span.role)
                let widthScale = span.field == "serialNumber" ? (type.bottomInk ?? .tall).width : 1
                var punctuationFont: CTFont?
                let y = -span.rise * size
                width += span.gap * size
                // The gate and both lines of the notice are single Chinese runs, including 12306 and 5B.
                if span.role == "body", span.field.isEmpty {
                    let whole = CTLineCreateWithAttributedString(NSAttributedString(string:span.text, attributes:[
                        .init(kCTFontAttributeName as String):font, .init(kCTForegroundColorFromContextAttributeName as String):true]))
                    glyphs.append((CGPoint(x:width,y:y),whole,nil,1,1))
                    width += CGFloat(CTLineGetTypographicBounds(whole,nil,nil,nil))
                    continue
                }
                for (index, char) in span.text.enumerated() {
                    if index > 0 { width += track }
                    let text = String(char)
                    if let face = PaperCatalog.specimenFace(span.field,char) {
                        let f = CTFontCreateWithName(face as CFString,em,nil)
                        if CTFontCopyPostScriptName(f) as String == face {
                            let line = CTLineCreateWithAttributedString(NSAttributedString(string:text, attributes:[
                                .init(kCTFontAttributeName as String):f, .init(kCTForegroundColorFromContextAttributeName as String):true]))
                            let advance = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
                            if let n = char.wholeNumberValue, let loops = type.overrides[group+text],
                               let m = metrics, m.origin.indices.contains(n), m.advance.indices.contains(n) {
                                let sx = advance / (em*m.advance[n])
                                glyphs.append((CGPoint(x:width+em*m.origin[n]*sx,y:y+em*m.baseline),nil,PaperType.path(loops).cgPath,em*m.scale,sx))
                            } else { glyphs.append((CGPoint(x:width,y:y),line,nil,1,1)) }
                            width += advance
                            continue
                        }
                    }
                    if span.field == "trainCode", let g = PaperCatalog.letters[text] {
                        let height = em * 1.04
                        glyphs.append((CGPoint(x:width + height*g.origin,y:y + height*g.baseline),nil,
                                       PaperType.path(g.loops).cgPath,height*g.scale,1))
                        width += height*g.advance
                        continue
                    }
                    if let n = char.asciiValue, (48...57).contains(n),
                       let m = metrics, m.advance.count == 10, m.origin.count == 10,
                       span.role == "body" || span.role == "train" || type.overrides[group+text] != nil {
                        let digit = Int(n-48), loops = type.loops(group,text)
                        if !loops.isEmpty {
                            let vectorSlot = em*m.advance[digit]
                            var slot = vectorSlot
                            if span.role != "body" && span.role != "train" {
                                let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,
                                    attributes:[.init(kCTFontAttributeName as String):font]))
                                slot = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
                            }
                            let scaleX: CGFloat = span.field == "trainCode" ? 0.94 : ["time","identity"].contains(span.field) ? 0.93 : 1
                            let sx = widthScale * slot/vectorSlot * scaleX
                            glyphs.append((CGPoint(x:width + (1-scaleX)*slot/2 + em*m.origin[digit]*sx, y:y + em*m.baseline),
                                           nil, PaperType.path(loops).cgPath, em*m.scale, sx))
                            width += slot*widthScale
                            continue
                        }
                    }
                    let punct = !span.field.isEmpty && ".:".contains(char)
                    if punct && punctuationFont == nil { punctuationFont = type.printFont(em, role:"punctuation") }
                    let latinScale: CGFloat = span.field == "seat" && char.isASCII && char.isLetter ? PaperCatalog.print.seatLetterSize :
                        (span.field == "trainCode" && char.isASCII && char.isLetter ? 0.96 : 1)
                    let letterFont = latinScale == 1 ? font : CTFontCreateCopyWithAttributes(font,em*latinScale,nil,nil)
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string:text, attributes:[
                        .init(kCTFontAttributeName as String): punct ? punctuationFont ?? font : letterFont,
                        .init(kCTForegroundColorFromContextAttributeName as String): true
                    ]))
                    let natural = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
                    let slot = span.field == "time" && char == ":" ? em*0.24 :
                        (punct ? (metrics?.advance.first.map { $0*em } ?? natural) : natural)
                    glyphs.append((CGPoint(x:width + (slot-natural)*widthScale/2,y:y),line,nil,1,widthScale))
                    width += slot*widthScale
                }
            }
            let squeeze = min(1,box.width/max(1,width))
            let remainder = box.width - width*squeeze
            let left = alignment == .center ? remainder/2 : alignment == .trailing ? remainder : 0
            graphics.withCGContext { cg in
                cg.translateBy(x:left,y:size)
                cg.scaleBy(x:squeeze,y:1)
                cg.setFillColor(colour.resolve(in:EnvironmentValues()).cgColor)
                for (point,line,path,scale,widthScale) in glyphs {
                    cg.saveGState()
                    cg.translateBy(x:point.x,y:point.y)
                    cg.scaleBy(x:widthScale,y:1)
                    if let path {
                        cg.scaleBy(x:scale,y:scale)
                        cg.addPath(path); cg.fillPath(using:.evenOdd)
                    } else if let line {
                        cg.scaleBy(x:1,y:-1)
                        cg.textMatrix = .identity; cg.textPosition = .zero
                        CTLineDraw(line,cg)
                    }
                    cg.restoreGState()
                }
            }
        }.accessibilityLabel(spans.map(\.text).joined())
    }
}
