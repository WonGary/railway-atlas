import CoreText
import Foundation
import RailwayCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum PostcardStyle: String, CaseIterable, Identifiable {
    case red, blue, map, paper, magnetic, voucher, night, inkMap
    case redReplica, blueReplica, voucherReplica
    case stockRed, stockBlue, stockReceipt

    var usesTicketStock: Bool { self == .stockRed || self == .stockBlue || self == .stockReceipt }

    var id: String { rawValue }

    var filenameCode: String { self == .inkMap ? "INK" : rawValue.uppercased() }

    var title: String {
        switch self {
        case .red: "经典红票"
        case .blue: "磁介蓝票"
        case .map: "路线明信片"
        case .paper: "旧式红纸票"
        case .magnetic: "蓝色磁介票"
        case .voucher: "报销凭证纪念版"
        case .night: "夜行线路卡"
        case .inkMap: "黑白线路卡"
        case .redReplica: "国铁红票复刻样张"
        case .blueReplica: "国铁蓝票复刻样张"
        case .voucherReplica: "电子发票（铁路电子客票）复刻样张"
        case .stockRed: "红色纸票 · 参考票面"
        case .stockBlue: "蓝色磁介票 · 参考票面"
        case .stockReceipt: "历史纸质报销凭证 · 蓝票收藏版"
        }
    }
}

struct PostcardMapLayers: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let provinceBoundaries = Self(rawValue: 1 << 0)
    static let nationalBoundaries = Self(rawValue: 1 << 1)
    static let majorCities = Self(rawValue: 1 << 2)
    static let allStations = Self(rawValue: 1 << 3)
    static let trainContext = Self(rawValue: 1 << 4)
    static let standard: Self = [.provinceBoundaries, .nationalBoundaries, .majorCities, .trainContext]

    var summary: String {
        if isEmpty { return "仅线路" }
        var values = ["线路"]
        if contains(.provinceBoundaries) { values.append("省界") }
        if contains(.nationalBoundaries) { values.append("国界") }
        if contains(.majorCities) { values.append("主要城市") }
        if contains(.allStations) { values.append("全站点") }
        if contains(.trainContext) { values.append("车次全线") }
        return values.joined(separator: " · ")
    }
}

struct PostcardBatchNumbers: Equatable {
    var top: String
    var manualBottom: String?

    static func increment(_ value: String) -> String {
        var bytes = Array(value.utf8)
        guard let last = bytes.last, (48...57).contains(last) else { return value }
        var i = bytes.count
        while i > 0, (48...57).contains(bytes[i - 1]) {
            i -= 1
            if bytes[i] < 57 {
                bytes[i] += 1
                return String(decoding: bytes, as: UTF8.self)
            }
            bytes[i] = 48
        }
        bytes.insert(49, at: i)
        return String(decoding: bytes, as: UTF8.self)
    }

    var next: Self {
        Self(top: Self.increment(top), manualBottom: manualBottom.map(Self.increment))
    }
}

struct RailwayPostcardTicket: Equatable, Sendable {
    enum Usage: String, CaseIterable, Sendable {
        case reimbursement = "仅供报销使用"
        case sameDayTrain = "限乘当日当次车"
        case refund = "退票费"
        case blank = "留空"
        case custom = "自定义"
    }
    enum Kind: String, CaseIterable, Sendable {
        case receipt = "报销凭证", ride = "乘车票", refund = "退票费凭证", transfer = "中转签证", through = "通票"
        var travel: Bool { self == .ride || self == .transfer || self == .through }
        var defaultUsage: Usage {
            switch self { case .ride: .sameDayTrain; case .receipt: .reimbursement; case .refund: .refund; default: .blank }
        }
    }
    var kind = Kind.receipt
    mutating func selectKind(_ value: Kind) { kind=value; usage=value.defaultUsage }
    mutating func selectUsage(_ value: Usage) {
        usage=value
        switch value { case .sameDayTrain: kind = .ride; case .reimbursement: kind = .receipt
        case .refund: kind = .refund; default: break }
    }
    var back = false
    var backText = ""
    var stripe = false
    var framed = true
    var named = true
    var document = ""
    var region = ""
    var documentLabel: String {
        guard named else { return "" }
        if document == "HZ" { return "HZ" + region.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(3) }
        return document == "JM" ? "JM" : ""
    }
    var acceptsDefaultPassenger: Bool { named && passengerName.isEmpty && identityNumber.isEmpty }
    func withDefaultPassenger(_ profile: TicketPassengerIdentity?) -> Self {
        guard acceptsDefaultPassenger, let profile else { return self }
        var copy = self
        copy.passengerName = profile.name; copy.identityNumber = profile.number
        copy.document = profile.document
        return copy
    }
    var maskedID: String { named ? TicketText.maskedIdentityNumber(identityNumber,placeholder:"",document:document) : "" }
    var shownPassenger: String { named ? passengerName : "" }
    var fifth: String { kind == .ride || kind == .refund ? usageText : "" }
    var sixth: String { kind == .refund ? "仅供报销使用" : (kind == .ride ? "" : usageText) }
    static let markOptions = ["学", "惠", "孩", "儿", "折", "优", "网", "现", "支"]
    var availableMarks: [String] { Self.markOptions.filter { kind.travel || !["网","现","支"].contains($0) } }
    static var classes: [String] { PaperCatalog.seats.map { $0[1] } }
    static let coaches = (1...24).map { String(format: "%02d", $0) }
    static func seats(for seatClass: String) -> [String] { PaperCatalog.places(seatClass) }
    mutating func selectClass(_ value: String) {
        seatClass = value
        let options = Self.seats(for: value)
        if !options.contains(seatNumber) { seatNumber = options[0] }
    }
    var ticketNumber = "R000000"
    /// 2015 版纸票左上角偶见的组号，1–4 位字母数字，留空不印。
    var groupNumber = ""
    /// 补票事由等短注记（如「客快」），只随文字码和编辑表单保留。
    var purpose = ""
    /// 始发改签、变更到站等签证注记。
    var visa = ""
    /// 通票的四项附加信息；票种为通票时替代第五、六行。
    var acceleration = ""
    var via = ""
    var finalStation = ""
    var validity = ""
    /// 2024 年全面数字化电子发票（铁路电子客票）的票面信息。
    var invoiceNumber = ""
    var invoiceDate = ""
    var buyerName = "个人"
    var buyerTaxID = ""
    var originalInvoiceNumber = ""
    var invoiceNote = ""
    var passengerName = ""
    var identityNumber = ""
    var fare = ""
    var fullTicketQR = false
    var printedFare: String {
        let value = fare.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^[0-9]+(?:\.0*)?$"#, options: .regularExpression) != nil else { return value }
        return String(value.prefix { $0 != "." }) + ".0"
    }
    var seatClass = "二等座"
    var coachNumber = "01"
    var seatNumber = "01A"
    var date = ""
    var departureTime = ""
    var route = ""
    var originLatin = ""
    var destinationLatin = ""
    var checkNumber = ""
    var marks: Set<String> = []
    var customMark = ""
    var orderedMarks: [String] { availableMarks.filter(marks.contains) }
    var ticketMark: String { (orderedMarks + [customMark]).joined() }
    var displayedMark: String { ticketMark.isEmpty ? "成人" : ticketMark }
    var paperSeat: PaperSeat { PaperSeat(seatNumber, seatClass: seatClass) }
    var seatLabel: String { paperSeat.label }
    var printedCoach: String { PaperSeat.coach(coachNumber) }
    var printedPlace: String { (printedCoach.isEmpty ? "" : printedCoach + "车") + seatLabel }
    private(set) var linksNumbers = true
    var printStationName = ""
    var printStationCode = "00000"
    var printStationHint = ""
    /// Candidate codes when one station name carries several TMIS codes.
    var printStationChoices: [String] = []
    /// The print station follows the departure station until the user types another one.
    var printStationFollowsOrigin = true
    /// Remembered choice per station name for names with several codes.
    static let printCodeChoiceKey = "railway-atlas-print-station-choice"

    static func officeStem(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        for suffix in ["自售","站售","售"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count); break
        }
        if name.hasSuffix("站") { name.removeLast() }
        return name.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    var printedIssuer: String {
        let value = issuer.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.isEmpty else { return value }
        let literal = printStationName.trimmingCharacters(in:.whitespacesAndNewlines)
        let station = Self.officeStem(printStationName)
        return station.isEmpty ? "" : literal.hasSuffix("售") ? literal : station + "售"
    }
    func printedDocument(blue: Bool) -> String {
        blue && document == "JM" && printedIssuer.hasSuffix("售") ? "" : documentLabel
    }
    mutating func setPrintStation(_ value: String, followsOrigin: Bool = false) {
        printStationName = value
        printStationFollowsOrigin = followsOrigin
        let name = Self.officeStem(value)
        printStationHint = ""
        printStationChoices = []
        guard !name.isEmpty else { printStationCode = "00000"; return }
        let codes = PaperCatalog.printStationCodes[name] ?? []
        if codes.count == 1 { printStationCode = codes[0]; return }
        if codes.isEmpty {
            printStationCode = ""
            printStationHint = "站码库未收录，请对照原票填写五位站码。"
            return
        }
        printStationChoices = codes
        let remembered = (UserDefaults.standard.dictionary(forKey: Self.printCodeChoiceKey) as? [String: String])?[name]
        printStationCode = remembered.flatMap { codes.contains($0) ? $0 : nil } ?? codes[0]
        printStationHint = "此站名有 \(codes.count) 个站码，可在右侧改选。"
    }
    mutating func choosePrintStationCode(_ code: String) {
        printStationCode = code
        let name = Self.officeStem(printStationName)
        guard printStationChoices.contains(code), !name.isEmpty else { return }
        var saved = UserDefaults.standard.dictionary(forKey: Self.printCodeChoiceKey) as? [String: String] ?? [:]
        saved[name] = code
        UserDefaults.standard.set(saved, forKey: Self.printCodeChoiceKey)
    }
    /// Departure station as issuing office, unless the user has typed another office.
    mutating func followOrigin(_ origin: String) {
        guard printStationFollowsOrigin else { return }
        let trimmed = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != printStationName else { return }
        setPrintStation(trimmed, followsOrigin: true)
    }
    var middleCode = "00010"
    /// True once the user edits digits 6–10; generated codes never overwrite it.
    var middleCodeEdited = false
    /// Numbers read from the original ticket are printed as they are; nothing is generated.
    mutating func applyPrinted(number: String?, serial: String?) {
        if let number = number.flatMap(PassportTicket.readNumber) { ticketNumber = number }
        guard let serial = serial.flatMap(PassportTicket.readSerial) else { return }
        let chars = Array(serial)
        let station = String(chars[0..<5]), middle = String(chars[5..<10]), date = String(chars[10..<14])
        if number.flatMap(PassportTicket.readNumber) == nil { ticketNumber = String(chars[14..<21]) }
        printStationName = PaperCatalog.printStationNames[station] ?? ""
        printStationCode = station; printStationChoices = []; printStationHint = ""; printStationFollowsOrigin = false
        middleCode = middle; middleCodeEdited = true
        dateCode = date
        fullSuffix = false
        linksNumbers = true
        if serialNumber != serial { manualSerial = serial; linksNumbers = false }
    }
    /// A different ride starts from the departure station and its own sale code again;
    /// manual values only belong to the ride they were typed for.
    mutating func beginRide(origin: String, seed: String) {
        printStationFollowsOrigin = true
        middleCodeEdited = false
        followOrigin(origin)
        assignSaleCode(seed: seed)
    }
    /// Sale method and window that stay fixed for one ride (see TicketSaleCode).
    mutating func assignSaleCode(seed: String) {
        guard !middleCodeEdited else { return }
        middleCode = TicketSaleCode.generate(seed: seed, agency: issuer.contains("代售"))
    }
    var issueDate = ""
    var dateCode = ""
    var fullSuffix = false
    var manualSerial = ""

    private static func numericCode(_ value: String, length: Int) -> Bool {
        value.count == length && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func codeForDate(_ value: String) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let parsed = formatter.date(from: value), formatter.string(from: parsed) == value else { return nil }
        return String(value.dropFirst(5).filter { $0 != "-" })
    }

    var serialValidationMessage: String? {
        guard Self.numericCode(printStationCode, length: 5) else { return "打印站代码应为五位数字" }
        guard Self.numericCode(middleCode, length: 5) else { return "中间代码应为五位数字" }
        if !dateCode.isEmpty {
            guard Self.numericCode(dateCode, length: 4) else { return "发售日期码应为四位数字" }
        } else if Self.codeForDate(issueDate.isEmpty ? date : issueDate) == nil {
            return "请填写有效发售日期或四位日期码"
        }
        let top = ticketNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !top.isEmpty, top.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return "上票号应填写英文字母或数字"
        }
        return nil
    }

    private var generatedSerial: String {
        guard serialValidationMessage == nil else { return "" }
        let top = ticketNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let saleCode = dateCode.isEmpty ? Self.codeForDate(issueDate.isEmpty ? date : issueDate)! : dateCode
        return printStationCode + middleCode + saleCode + (fullSuffix ? top : String(top.suffix(7)))
    }

    var serialNumber: String {
        linksNumbers ? generatedSerial : manualSerial
    }

    /// Deterministic digit string for sample invoice numbers. Same draft, same digits.
    static func stableDigits(_ seed: String, count: Int) -> String {
        var value: UInt64 = 14_695_981_039_346_656_037
        for byte in seed.utf8 {
            value ^= UInt64(byte)
            value = value &* 1_099_511_628_211
        }
        var digits = ""
        while digits.count < count {
            value = value &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            digits.append(String(value % 10))
        }
        return String(digits.prefix(count))
    }

    /// 2026-11-26 → 2026年11月26日；无法解析时原样返回。
    static func chineseDate(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespaces)
        let parts = value.split(separator: "-")
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return value }
        return "\(parts[0])年\(parts[1])月\(parts[2])日"
    }

    var invoiceValidationMessage: String? {
        let value = invoiceNumber.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return Self.numericCode(value, length: 20) ? nil : "发票号码应为 20 位数字"
    }

    var printedInvoiceDate: String {
        Self.chineseDate(invoiceDate.isEmpty ? date : invoiceDate)
    }

    /// 20 位：年度后两位＋行政区划两位＋开具渠道一位＋15 位顺序码。
    var printedInvoiceNumber: String {
        let entered = invoiceNumber.trimmingCharacters(in: .whitespaces)
        if Self.numericCode(entered, length: 20) { return entered }
        let raw = invoiceDate.isEmpty ? date : invoiceDate
        let year = raw.count >= 4 && raw.prefix(4).allSatisfy(\.isNumber) ? String(raw.prefix(4).suffix(2)) : "25"
        let region = Self.numericCode(printStationCode, length: 5) && printStationCode != "00000" ? String(printStationCode.prefix(2)) : "11"
        let sequence = Self.stableDigits("发票|\(serialNumber)|\(ticketNumber)|\(raw)|\(fare)", count: 15)
        return year + region + "1" + sequence
    }

    var printedElectronicTicketNumber: String {
        "E" + Self.stableDigits("电子客票|\(printedInvoiceNumber)|\(serialNumber)", count: 20)
    }

    /// 铁路旅客运输适用 9% 税率；票价为含税价，拆出金额和税额供票面参考。
    var invoiceAmounts: (net: String, tax: String)? {
        let raw = fare.trimmingCharacters(in: .whitespaces)
        guard let gross = Double(raw), gross >= 0 else { return nil }
        let net = gross / 1.09
        return (String(format: "%.2f", net), String(format: "%.2f", gross - net))
    }

    /// 通票用加快等级、经由、终到站和有效期替代普通票的第五、六行。
    var throughLine1: String {
        guard kind == .through else { return fifth }
        return [acceleration, via.isEmpty ? "" : "经由 \(via)",
                finalStation.isEmpty ? "" : "至 \(finalStation)站"]
            .filter { !$0.isEmpty }.joined(separator: "　")
    }
    var throughLine2: String {
        guard kind == .through else { return sixth }
        return validity.isEmpty ? "" : "\(validity)日内到有效"
    }

    mutating func linkNumbers(_ linked: Bool) {
        guard linked != linksNumbers else { return }
        if !linked && manualSerial.isEmpty { manualSerial = generatedSerial }
        linksNumbers = linked
    }
    var usage: Usage = .reimbursement
    var customUsage = ""
    var usageText: String {
        if usage == .blank { return "" }
        return usage == .custom ? customUsage.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces) : usage.rawValue
    }
    static let notices = [["买票请到12306 发货请到95306","中国铁路祝您旅途愉快"],
                          ["报销凭证 遗失不补","退票改签请交回车站"],
                          ["温馨提示：本次列车途经琼州海峡，特殊季节遇台风等恶劣天气，","轮渡可能停航，敬请关注天气预报。"]]
    var notice = Self.notices[0][0]
    var secondNotice = Self.notices[0][1]
    var issuer = ""

    mutating func randomizeNumbers() {
        ticketNumber = "R\(String(format: "%06d", Int.random(in: 0...999_999)))"
        if !middleCodeEdited {
            middleCode = TicketSaleCode.generate(seed: "\(ticketNumber)|\(Int.random(in: 0...Int(Int32.max)))",
                                                 agency: issuer.contains("代售"))
        }
        if !linksNumbers && !generatedSerial.isEmpty { manualSerial = generatedSerial }
    }

    mutating func randomizePassenger() {
        passengerName = ["林", "陈", "许", "李", "周"].randomElement()! + ["小舟", "青禾", "晓宁", "文远"].randomElement()!
        identityNumber = "RA\(Int.random(in: 10...99))****\(String(format: "%04d", Int.random(in: 0...9_999)))"
    }

    static func forJourney(_ journey: RailJourney) -> Self {
        var value = Self()
        value.date = journey.date
        value.departureTime = journey.departure
        value.route = routeText(from: journey.from, to: journey.to)
        value.originLatin = TicketText.stationLatin(for: journey.from)
        value.destinationLatin = TicketText.stationLatin(for: journey.to)
        value.followOrigin(journey.from)
        value.assignSaleCode(seed: TicketSaleCode.seed(origin: journey.from, destination: journey.to,
                                                       date: journey.date, train: journey.train))
        value.applyPassport(journey.ticket)
        return value
    }
    mutating func applyPassport(_ t: PassportTicket?) {
        guard let t else { return }
        seatClass = t.seatClass; coachNumber = t.coach
        seatNumber = t.seat
        fare = t.fare
        if let read = t.printedMarks { marks = Set(read.map(String.init)) }
        if t.attribute == "学生票" { marks.insert("学") } else { marks.remove("学") }
        if t.attribute == "优惠票" { marks.insert("惠") }
        if let printed = t.paperKind.flatMap(Kind.init(rawValue:)) {
            selectKind(printed)
            if let text = t.paperUsage?.components(separatedBy:" / ").first, !text.isEmpty {
                usage = Usage(rawValue: text) ?? .custom
                customUsage = text
            }
        }
        if t.printedNumber != nil || t.printedSerial != nil { applyPrinted(number: t.printedNumber, serial: t.printedSerial) }
    }

    static func randomSample(for journey: RailJourney) -> Self {
        var value = forJourney(journey)
        value.randomizeNumbers()
        value.randomizePassenger()
        value.fare = String(format: "%.2f", Double.random(in: 12...699))
        value.seatClass = ["二等座", "一等座", "软卧", "硬卧"].randomElement() ?? "二等座"
        value.coachNumber = String(format: "%02d", Int.random(in: 1...16))
        value.seatNumber = seats(for: value.seatClass).randomElement() ?? "01A"
        value.checkNumber = "\(Int.random(in: 1...9))A\(Int.random(in: 1...9))"
        value.marks = [Set<String>(), ["学","惠"], ["惠"]].randomElement() ?? []
        return value
    }

    static func routeText(from: String, to: String) -> String {
        let start = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = to.trimmingCharacters(in: .whitespacesAndNewlines)
        if start.isEmpty && end.isEmpty { return "" }
        if start.isEmpty { return "出发站 → \(end)" }
        if end.isEmpty { return "\(start) → 到达站" }
        return "\(start) → \(end)"
    }
}

enum TicketTypography {
    static func chinese(_ style: PostcardStyle, size: Double) -> Font {
        let serif = [.red, .paper, .voucher, .redReplica, .voucherReplica].contains(style)
        let candidates = serif
            ? ["STSongti-SC-Bold", "STSongtiSC-Bold", "Songti SC"]
            : ["STHeitiSC-Medium", "STHeitiSC-Light", "Heiti SC", "PingFang SC"]
        return resolved(candidates, size: size, fallbackWeight: serif ? .semibold : .medium,
                        design: serif ? .serif : .default)
    }

    static func digits(_ size: Double) -> Font {
        resolved(["Menlo-Regular", "Menlo"], size: size, fallbackWeight: .regular, design: .monospaced)
    }

    static func latin(_ size: Double, weight: Font.Weight = .regular) -> Font {
        resolved(["HelveticaNeue", "Helvetica"], size: size, fallbackWeight: weight, design: .default)
    }

    private static func resolved(
        _ names: [String],
        size: Double,
        fallbackWeight: Font.Weight,
        design: Font.Design
    ) -> Font {
        for name in names {
            let font = CTFontCreateWithName(name as CFString, size, nil)
            if String(CTFontCopyPostScriptName(font)) == name {
                return .custom(name, fixedSize: size)
            }
        }
        return .system(size: size, weight: fallbackWeight, design: design)
    }
}

enum TicketText {
    static func stationInitials(_ name: String) -> String {
        var station = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if station.hasSuffix("站"), station.count > 1 { station.removeLast() }
        // A place name determines the pronunciation of these polyphonic characters.
        for (prefix, spelling) in [("重庆", "chong qing"), ("长春", "chang chun"), ("长沙", "chang sha"),
                                   ("长治", "chang zhi"), ("厦门", "xia men"), ("六安", "lu an")] where station.hasPrefix(prefix) {
            station = spelling + " " + station.dropFirst(prefix.count)
            break
        }
        let latin = (station.applyingTransform(.mandarinToLatin, reverse: false) ?? station)
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let tokens = latin.split { !$0.isLetter && !$0.isNumber }
        let initials = tokens.map { $0.allSatisfy(\.isNumber) ? String($0) : String($0.prefix(1)) }.joined()
        return initials.isEmpty ? "NA" : String(initials.uppercased().prefix(32))
    }

    static func postcardName(style: PostcardStyle, date: String, train: String, from: String, to: String) -> String {
        let day = date.filter { $0.isASCII && $0.isNumber }
        let service = train.uppercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "_")
        return "\(style.filenameCode)-\(day.isEmpty ? "NA" : String(day.prefix(8)))-\(service.isEmpty ? "NA" : String(service.prefix(32)))-\(stationInitials(from))-\(stationInitials(to))"
    }

    static func stationLatin(for station: String) -> String {
        let clean = station.replacingOccurrences(of: "站", with: "")
        let known: [String: String] = [
            "北京": "Beijing", "上海": "Shanghai", "广州": "Guangzhou", "深圳": "Shenzhen",
            "天津": "Tianjin", "重庆": "Chongqing", "西安": "Xi'an", "成都": "Chengdu",
            "武汉": "Wuhan", "南京": "Nanjing", "杭州": "Hangzhou", "郑州": "Zhengzhou",
            "济南": "Jinan", "青岛": "Qingdao", "长沙": "Changsha", "昆明": "Kunming",
            "福州": "Fuzhou", "厦门": "Xiamen", "沈阳": "Shenyang", "长春": "Changchun",
            "哈尔滨": "Harbin", "太原": "Taiyuan", "南昌": "Nanchang", "合肥": "Hefei",
            "贵阳": "Guiyang", "兰州": "Lanzhou", "乌鲁木齐": "Urumqi", "香港西九龙": "Hong Kong",
            "澳门": "Macao", "苏州": "Suzhou", "宁波": "Ningbo", "石家庄": "Shijiazhuang"
        ]
        if let value = known[clean] {
            return value
        }
        let latin = clean.applyingTransform(.mandarinToLatin, reverse: false)?
            .folding(options: .diacriticInsensitive, locale: Locale(identifier:"en_US_POSIX"))
        guard let latin, !latin.isEmpty else { return "" }
        guard clean.unicodeScalars.contains(where:{ (0x3400...0x9fff).contains($0.value) }) else { return clean }
        let joined = latin.split(whereSeparator:\.isWhitespace).joined().lowercased()
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    static func displayed(_ value: String, placeholder: String) -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? placeholder : clean
    }

    static func maskedIdentityNumber(_ value: String, placeholder: String, document: String = "") -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return placeholder }

        var chars = Array(clean.filter { !$0.isWhitespace && $0 != "-" })
        let resident = document == "JM" || (document.isEmpty && String(chars).range(of:"^(?:[0-9]{15}|[0-9]{17}[0-9Xx])$",options:.regularExpression) != nil)
        let range = resident && chars.count>=14 ? 10..<14 : max(0,chars.count-2)..<chars.count
        for i in range { chars[i]="*" }
        return String(chars)
    }
}

private struct AlbumArchive: Identifiable {
    let id = UUID()
    let url: URL
    let count: Int
}

struct RailwayPostcardView: View {
    @EnvironmentObject private var model: ExperienceStore
    @EnvironmentObject private var passport: JourneyStore

    private var style: PostcardStyle { model.postcardStyle }
    private var journey: RailJourney { model.postcardDraft }
    private var caption: String { model.postcardCaption }

    @State private var exporting = false
    @State private var format = PostcardOutput.png
    @State private var shareURL: URL?
    @State private var shareCode: CGImage?
    @State private var shareKey = ""
    @State private var printShareCode = false
    @State private var output = PostcardDocument(Data())
    @State private var error: String?
    @State private var route: RailTrackJourney?
    @State private var loadedKey = ""
    @State private var preparing = false
    @State private var albumOpen = false
    @State private var albumFiles: [URL] = []
    @State private var albumSelection = Set<URL>()
    @State private var albumArchive: AlbumArchive?
    @State private var batchArchive: AlbumArchive?
    @State private var running: Task<Void, Never>?
    @State private var progress = ""
    @State private var lastArchiveURL: URL?
    @State private var confirmingAlbumDelete = false
    @State private var albumMessage = ""
    private func albumDirectory() throws -> URL {
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let path = base.appendingPathComponent("RailwayAtlas/PostcardAlbum", isDirectory:true)
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
        return path
    }
    private func readAlbum() {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: albumDirectory(), includingPropertiesForKeys: [.creationDateKey])
            albumFiles = files.filter { $0.pathExtension == "png" }.sorted {
                let first = try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate
                let second = try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate
                return (first ?? .distantPast) > (second ?? .distantPast)
            }
        }
        catch { albumMessage = error.localizedDescription }
    }
    private func deleteAlbum(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        do {
            for url in urls { try FileManager.default.removeItem(at: url) }
            albumSelection.subtract(urls)
            readAlbum()
            albumMessage = "已删除 \(urls.count) 张明信片。"
        } catch { albumMessage = error.localizedDescription }
    }
    private func packageAlbumSelection() {
        let urls = albumFiles.filter { albumSelection.contains($0) }
        guard !urls.isEmpty, running == nil else { return }
        running = Task {
            defer { running = nil; progress = "" }
            do {
                let target = newArchiveURL(count: urls.count)
                let zip = try PostcardZip(at: target)
                for (index, url) in urls.enumerated() {
                    progress = "正在打包 \(index + 1) / \(urls.count)"
                    try await zip.append(stem: url.deletingPathExtension().lastPathComponent,
                                         png: Data(contentsOf: url, options: .mappedIfSafe))
                }
                try await zip.finish()
                lastArchiveURL = target
                albumArchive = AlbumArchive(url: target, count: urls.count)
                albumMessage = ""
            } catch is CancellationError { albumMessage = "已取消打包。" }
            catch { albumMessage = error.localizedDescription }
        }
    }

    private func newArchiveURL(count: Int) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("铁路明信片-\(count)张-\(UUID().uuidString.prefix(8)).zip")
    }

    private func clearArchive() {
        if let url = lastArchiveURL { try? FileManager.default.removeItem(at: url) }
        lastArchiveURL = nil
    }

    private func archivePanel(_ archive: AlbumArchive, done: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Text("已打包 \(archive.count) 张明信片").font(.headline)
            ShareLink(item: archive.url) { Label("导出 ZIP", systemImage: "square.and.arrow.up") }
            Button("完成", action: done)
        }.padding()
        #if os(macOS)
        .frame(minWidth: 320, minHeight: 180)
        #else
        .presentationDetents([.height(200), .medium])
        #endif
    }

    private var workProgress: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(progress).font(.caption).monospacedDigit()
            Spacer()
            Button("取消") { running?.cancel() }
        }
    }

    private func collect(_ bytes: Data, stem: String, directory: URL) throws -> URL {
        var copy = 1
        while true {
            let filename = copy == 1 ? "\(stem).png" : "\(stem)-\(copy).png"
            let url = directory.appendingPathComponent(filename)
            do {
                try bytes.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                copy += 1
            }
        }
    }
    @State private var retry = 0
    @State private var ticket = RailwayPostcardTicket()
    @AppStorage(TicketPassengerVault.defaultKey) private var useLocalPassenger = false
    @AppStorage(TicketPassengerVault.revisionKey) private var passengerRevision = 0
    @State private var localPassenger: TicketPassengerIdentity?
    @State private var passengerNotice: String?
    private var canUsePassenger: Bool {
        useLocalPassenger && ticket.acceptsDefaultPassenger
    }
    private var printedTicket: RailwayPostcardTicket {
        ticket.withDefaultPassenger(canUsePassenger ? localPassenger : nil)
    }
    private struct TicketSeed: Equatable {
        let id: UUID, route: String, fields: PassportTicket?
    }
    @State private var ticketSeed: TicketSeed?
    private var currentTicketSeed: TicketSeed { TicketSeed(id:journey.id,route:routeKey,fields:journey.ticket) }
    @State private var mapLayers = PostcardMapLayers.standard
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var actionLayout: AnyLayout {
        #if os(iOS)
        if horizontalSizeClass == .compact { return AnyLayout(VStackLayout(alignment:.leading, spacing:8)) }
        #endif
        return AnyLayout(HStackLayout(alignment:.center, spacing:12))
    }

    private var routeKey: String {
        journey.duplicateKey
            + (journey.timetable?.id ?? "")
            + (journey.timetable?.routing?.providerID ?? "")
    }

    private var currentRoute: RailTrackJourney? {
        loadedKey == routeKey ? route : nil
    }

    private var canExport: Bool {
        currentRoute != nil || (style.usesTicketStock && [journey.train, journey.date, journey.from, journey.to]
            .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    private var ticketCode: CGImage? { printShareCode && shareKey == routeKey ? shareCode : nil }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width >= 980 {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView { previewColumn.padding(AtlasMetrics.xl) }
                        .frame(maxWidth: .infinity)
                    Divider()
                    ScrollView { editorColumn.padding(AtlasMetrics.xl) }
                        .frame(width: min(460, max(380, proxy.size.width * 0.36)))
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: AtlasMetrics.xl) {
                        previewColumn
                        editorColumn
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(AtlasMetrics.l)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onChange(of:"\(canUsePassenger):\(passengerRevision)",initial:true) { _,_ in
            localPassenger = nil; passengerNotice = nil
            guard canUsePassenger else { return }
            do {
                localPassenger = try TicketPassengerVault.current.readForReceipt()
                if localPassenger == nil { passengerNotice = "还没有保存本人信息。" }
            } catch { passengerNotice = error.localizedDescription }
        }
        .onChange(of: journey.from) { _, _ in
            model.postcardDraft.updateBoardingTime()
        }
        .onChange(of:style) { _,newStyle in
            if newStyle.usesTicketStock { ticket.selectKind(newStyle == .stockReceipt ? .receipt : .ride) }
        }
        .onChange(of:currentTicketSeed,initial:true) { _,seed in
            if ticketSeed != seed {
                if ticketSeed?.fields != nil && seed.fields == nil {
                    ticket.seatClass = ""; ticket.coachNumber = ""; ticket.seatNumber = ""; ticket.fare = ""; ticket.marks.remove("学")
                }
                synchronizeTicket(newRide: ticketSeed?.id != seed.id || ticketSeed?.route != seed.route)
                shareCode = nil
                shareURL = nil
                shareKey = ""
                printShareCode = false
                ticketSeed = seed
            }
        }
        .task(id: routeKey + "/\(retry)") {
            let key = routeKey
            let draft = journey
            route = nil
            loadedKey = ""
            error = nil
            preparing = true
            do {
                try await Task.sleep(for: .milliseconds(100))
                let result = try await model.passengerRoute(draft, retryMissing: retry > 0)
                try Task.checkCancellation()
                route = result
                loadedKey = key
                preparing = false
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    preparing = false
                }
            }
        }
        .sheet(isPresented:$albumOpen) {
            VStack(alignment:.leading) {
                HStack {
                    Text("明信片合集 · \(albumFiles.count) 张").font(.headline)
                    Spacer()
                    Button("关闭") { albumOpen = false }.disabled(running != nil)
                }
                HStack(spacing: 12) {
                    Button(albumFiles.count == albumSelection.count && !albumFiles.isEmpty ? "取消全选" : "全选") {
                        albumSelection = albumSelection.count == albumFiles.count ? [] : Set(albumFiles)
                    }
                    .disabled(albumFiles.isEmpty)
                    Button("打包所选", systemImage:"archivebox") { packageAlbumSelection() }
                        .disabled(albumSelection.isEmpty)
                    Spacer(minLength: 0)
                    Menu { Button("删除所选", role:.destructive) { confirmingAlbumDelete = true } }
                        label: { Label("更多", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                        .disabled(albumSelection.isEmpty)
                }.font(.subheadline).lineLimit(1).disabled(running != nil)
                if running != nil { workProgress }
                if albumFiles.isEmpty { Text("还没有收藏。请在票面预览上方点「收藏当前票面」。") }
                if !albumMessage.isEmpty { Text(albumMessage).font(.caption).foregroundStyle(.secondary) }
                ScrollView { LazyVStack {
                    ForEach(albumFiles,id:\.self) { url in
                        HStack(alignment:.top, spacing:8) {
                            Button {
                                if albumSelection.contains(url) { albumSelection.remove(url) } else { albumSelection.insert(url) }
                            } label: {
                                Image(systemName: albumSelection.contains(url) ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(albumSelection.contains(url) ? "取消选择" : "选择")
                            VStack {
                                #if os(macOS)
                                if let image = NSImage(contentsOf:url) { Image(nsImage:image).resizable().scaledToFit() }
                                #else
                                if let image = UIImage(contentsOfFile:url.path) { Image(uiImage:image).resizable().scaledToFit() }
                                #endif
                                HStack {
                                    ShareLink(item:url) { Label("导出此张",systemImage:"square.and.arrow.up") }
                                    Button("删除", role:.destructive) { deleteAlbum([url]) }
                                }
                            }
                        }.padding(.bottom,6)
                    }
                } }.disabled(running != nil)
            }.padding()
            .interactiveDismissDisabled(running != nil)
            #if os(macOS)
            .frame(minWidth:520,minHeight:420)
            #endif
            .confirmationDialog("删除所选 \(albumSelection.count) 张明信片？", isPresented:$confirmingAlbumDelete) {
                Button("删除", role:.destructive) { deleteAlbum(Array(albumSelection)) }
                Button("取消", role:.cancel) {}
            } message: { Text("只删除本机合集里的图片，不影响票面编辑。") }
            .sheet(item:$albumArchive, onDismiss: clearArchive) { archive in archivePanel(archive) { albumArchive = nil } }
        }
        .sheet(item:$batchArchive, onDismiss: clearArchive) { archive in archivePanel(archive) { batchArchive = nil } }
        .onDisappear { running?.cancel() }
        .fileExporter(
            isPresented: $exporting,
            document: output,
            contentType: format.type,
            defaultFilename: postcardName
        ) { result in
            if case .failure(let error) = result {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: 预览栏：样式、图层、收藏与导出都在票面上方一行。
    @ViewBuilder private var previewToolbar: some View {
        #if os(iOS)
        if horizontalSizeClass == .compact {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    stylePicker.layoutPriority(1)
                    Spacer(minLength: 4)
                    layersMenu.fixedSize()
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) { previewActions }.fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 44)
                }
            }.font(.subheadline).controlSize(.small).lineLimit(1)
        } else { widePreviewToolbar }
        #else
        widePreviewToolbar
        #endif
    }
    private var widePreviewToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AtlasMetrics.s) {
                stylePicker
                layersMenu
                Spacer(minLength: AtlasMetrics.s)
                previewActions
            }
            VStack(alignment: .leading, spacing: AtlasMetrics.s) {
                HStack(spacing: AtlasMetrics.s) { stylePicker; layersMenu }
                HStack(spacing: AtlasMetrics.s) { previewActions }
            }
        }
    }

    private var stylePicker: some View {
        Picker("样式", selection: $model.postcardStyle) {
            ForEach(PostcardStyle.allCases) { item in Text(item.title).tag(item) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(maxWidth: 300)
        .help("票面样式")
    }

    private var layersMenu: some View {
        Menu("图层", systemImage: "square.3.layers.3d") {
            Toggle("省界", isOn: layerBinding(.provinceBoundaries))
            Toggle("国界", isOn: layerBinding(.nationalBoundaries))
            Toggle("主要城市", isOn: layerBinding(.majorCities))
            Toggle("全站点", isOn: layerBinding(.allStations))
            Toggle("淡显车次全线", isOn: layerBinding(.trainContext))
            Divider()
            Button("恢复标准图层") { mapLayers = .standard }
            Button("仅显示线路") { mapLayers = [] }
        }
        .help("当前图层：\(mapLayers.summary)")
        .fixedSize()
    }

    @ViewBuilder private var previewActions: some View {
        Button("随机样张", systemImage: "dice") {
            ticket = .randomSample(for: journey)
            ticket.selectKind(style == .stockReceipt ? .receipt : .ride)
        }
        .help("随机生成样张")
        Button("合集", systemImage: "photo.on.rectangle") { readAlbum(); albumOpen = true }
            .help("本机明信片合集")
        Button("收藏", systemImage: "star") { export(.png, toAlbum:true) }
            .disabled(!canExport)
            .help("收藏当前票面到本机合集")
        Menu("导出", systemImage: "square.and.arrow.up") {
            ForEach(PostcardOutput.allCases, id:\.self) { item in
                Button(item.title) { export(item) }
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canExport)
        .fixedSize()
        HelpBubble(text: "纸票小码包含日期、车次、起讫站、上票号和项目网址。「完整票面文字码」还包含票面姓名和脱敏证件号。票据 PDF 为 85.6 × 54 毫米，打印时选择 100% 比例。")
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.m) {
            if !model.postcardBatch.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                  HStack(spacing: 10) {
                    Text("批量明信片")
                    Text("\(model.postcardBatchIndex + 1) / \(model.postcardBatch.count)")
                        .monospacedDigit()
                    Spacer(minLength: AtlasMetrics.s)
                    Button("上一张", systemImage: "chevron.left") { stepBatch(-1) }.labelStyle(.iconOnly)
                        .disabled(model.postcardBatchIndex == 0)
                    Button("下一张", systemImage: "chevron.right") { stepBatch(1) }.labelStyle(.iconOnly)
                        .disabled(model.postcardBatchIndex >= model.postcardBatch.count - 1)
                    Menu {
                        Button("收藏并下一张") {
                            if export(.png, toAlbum: true) { stepBatch(1) }
                        }.disabled(!canExport || model.postcardBatchIndex >= model.postcardBatch.count - 1)
                        Button("移除当前", role: .destructive) { model.removeCurrentPostcardFromBatch() }
                        Button("完成批量") { model.clearPostcardBatch() }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("批量明信片选项")
                  }.disabled(running != nil)
                  if running != nil { workProgress }
                  else {
                    HStack(spacing: 14) {
                        Button("全部打包", systemImage: "archivebox") { startBatch(zipOnly: true) }
                            .accessibilityIdentifier("postcard-batch-zip")
                        Button("全部收藏", systemImage: "star") { startBatch(zipOnly: false) }
                            .accessibilityIdentifier("postcard-batch-save")
                    }.buttonStyle(.bordered).controlSize(.small)
                  }
                }.lineLimit(1)
                .font(.caption)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("postcard-batch-bar")
            }
            previewToolbar.disabled(running != nil)
            GeometryReader { proxy in
                    TicketPostcardArt(
                        style: style,
                        journey: journey,
                        caption: caption,
                        legs: currentRoute?.legs,
                        referenceLegs: currentRoute?.referenceLegs ?? [],
                        stations: currentRoute?.stations ?? [],
                        ticket: printedTicket,
                        mapLayers: mapLayers,
                        shareCode: ticketCode
                    )
                    .frame(width: 760, height: 440)
                    .scaleEffect(min(proxy.size.width / 760, 1), anchor: .topLeading)
            }
            .frame(maxWidth: 760)
            .aspectRatio(760.0 / 440, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("postcard-preview")

            Group {
                if preparing {
                    ProgressView("正在匹配并截取乘车区间…").controlSize(.small)
                }
                    if let route = currentRoute {
                        Text("实际乘车区间 \(journey.from) → \(journey.to) · \(Int(route.distance / 1000)) km 地图轨道 · \(route.stations.count) 个经停站")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if style.usesTicketStock && canExport {
                        Text("可按手填行程导出收藏票。路线图和区间分享码需要匹配铁路径路。").font(.caption).foregroundStyle(.secondary)
                    }
                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                if !albumMessage.isEmpty { Text(albumMessage) }
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            actionLayout {
                    if style.usesTicketStock {
                        Toggle("完整票面文字码", isOn: $ticket.fullTicketQR)
                    }
                    Button("准备公开区间", systemImage:"square.and.arrow.up") {
                        let key = routeKey, draft = journey
                        shareURL = nil; shareCode = nil; shareKey = ""; printShareCode = false
                        Task {
                            do {
                                let url = try await PostcardRouteShare.url(draft)
                                guard key == routeKey else { return }
                                shareCode = PostcardRouteShare.qr(url)
                                shareURL = url
                                shareKey = key
                                error = nil
                            } catch { if key == routeKey { self.error = error.localizedDescription } }
                        }
                    }.disabled(currentRoute == nil)
                    if shareKey == routeKey, let shareURL {
                        Text("对方能看到乘车日期、公开车次、上下车站和开点。链接不含票面、座位或备注。")
                            .font(.caption).foregroundStyle(.secondary)
                        ShareLink("分享公开车次区间", item:shareURL)
                        Button("复制公开链接") { AssistantClipboard.copy(shareURL.absoluteString) }
                        if let shareCode {
                            Image(decorative:shareCode, scale:1).interpolation(.none).resizable().frame(width:120,height:120)
                            if style.usesTicketStock {
                                Toggle("用区间链接替换票面文字码", isOn: $printShareCode)
                            }
                            Button("保存纯二维码图片") {
                                do { format = .png; output = PostcardDocument(try format.encode(shareCode)); exporting = true }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                }
        }
    }

    // MARK: 编辑栏：行程在上，本人信息一行，其余字段折叠成组。
    private var editorColumn: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.m) {
            HStack(spacing: AtlasMetrics.s) {
                Text("行程").font(.headline)
                Spacer(minLength: AtlasMetrics.s)
                    Menu("从护照选") {
                        ForEach(passport.journeys.prefix(100)) { item in
                            Button("\(item.date) \(item.from) → \(item.to)") {
                                model.postcardDraft = item
                            }
                        }
                    }
                    .disabled(passport.journeys.isEmpty)
                .fixedSize()
                Button("同步票面", systemImage: "arrow.triangle.2.circlepath") { synchronizeTicket() }
                    .help("按乘车记录同步票面")
                Button("重新匹配", systemImage: "arrow.clockwise") { retry += 1 }
                    .help("重新匹配乘车路线")
                    .disabled(preparing)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("出发站")
                    TextField("出发站", text: $model.postcardDraft.from)
                    Text("到达站")
                    TextField("到达站", text: $model.postcardDraft.to)
                }
                GridRow {
                    Text("车次")
                    TextField("车次", text: $model.postcardDraft.train)
                    Text("乘车日期")
                    TextField("YYYY-MM-DD", text: $model.postcardDraft.date)
                }
                GridRow {
                    Text("发车")
                    TextField("HH:mm", text: $model.postcardDraft.departure)
                    Text("寄语")
                    TextField("写一句旅途寄语", text: $model.postcardCaption)
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(.subheadline)

            PostcardIdentityRow(enabled: $useLocalPassenger, profile: localPassenger, notice: passengerNotice,
                                overridden: !ticket.passengerName.isEmpty || !ticket.identityNumber.isEmpty,
                                named: ticket.named)
            PostcardTicketEditor(ticket: $ticket, origin: journey.from, showUsage: style.usesTicketStock,
                                 redStock: style == .stockRed, showInvoice: style == .voucherReplica)
            TimetableLibraryPanel(library: model.library, select: { model.postcardDraft = $0.draftJourney }, expanded: false)
            if style.usesTicketStock {
                DisclosureGroup("关于历史纸票") {
                    Text("自 2025 年 10 月 1 日起，境内铁路客运普遍使用电子发票。当时，跨境车票、应急纸质车票及通过铁路客票系统以外渠道办理的非实名制车票沿用原报销凭证。这里可按任意乘车日期制作旅程收藏。[铁路公告](https://www.12306.cn/mormhweb/zxdt/202410/t20241023_43048.html)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func layerBinding(_ layer: PostcardMapLayers) -> Binding<Bool> {
        Binding(
            get: { mapLayers.contains(layer) },
            set: { enabled in
                if enabled {
                    mapLayers.insert(layer)
                } else {
                    mapLayers.remove(layer)
                }
            }
        )
    }

    private func stepBatch(_ delta: Int) {
        let current = model.postcardBatchIndex
        let target = current + delta
        guard model.postcardBatch.indices.contains(target) else { return }
        let numbers = PostcardBatchNumbers(top: ticket.ticketNumber,
                                          manualBottom: ticket.linksNumbers ? nil : ticket.manualSerial)
        let sourceID = model.postcardBatch[current].id
        if model.batchNumbers[sourceID] != numbers {
            for ride in model.postcardBatch.dropFirst(current + 1) {
                model.batchNumbers.removeValue(forKey: ride.id)
            }
        }
        model.batchNumbers[sourceID] = numbers
        let targetRide = model.postcardBatch[target]
        if delta > 0, model.batchNumbers[targetRide.id] == nil {
            model.batchNumbers[targetRide.id] = numbers.next
        }
        model.stepPostcardBatch(delta)
    }

    private func synchronizeTicket(newRide: Bool = false) {
        // A gate is a property of this draft; a passport trip has no verified gate field.
        ticket.checkNumber = ""
        ticket.date = journey.date
        ticket.departureTime = journey.departure
        ticket.route = RailwayPostcardTicket.routeText(from: journey.from, to: journey.to)
        ticket.originLatin = TicketText.stationLatin(for: journey.from)
        ticket.destinationLatin = TicketText.stationLatin(for: journey.to)
        let seed = TicketSaleCode.seed(origin: journey.from, destination: journey.to, date: journey.date, train: journey.train)
        if newRide { ticket.beginRide(origin: journey.from, seed: seed) }
        else { ticket.followOrigin(journey.from); ticket.assignSaleCode(seed: seed) }
        if let numbers = model.batchNumbers[journey.id] {
            ticket.ticketNumber = numbers.top
            ticket.linkNumbers(numbers.manualBottom == nil)
            ticket.manualSerial = numbers.manualBottom ?? ""
        }
        ticket.applyPassport(journey.ticket)
    }

    private var postcardName: String {
        TicketText.postcardName(style: style, date: ticket.date.isEmpty ? journey.date : ticket.date,
                                train: journey.train, from: journey.from, to: journey.to)
    }

    private func startBatch(zipOnly: Bool) {
        guard running == nil, !model.postcardBatch.isEmpty else { return }
        var rides = model.postcardBatch
        let index = model.postcardBatchIndex
        guard rides.indices.contains(index) else { return }
        rides[index] = journey
        let template = ticket, selectedStyle = style, selectedCaption = caption, layers = mapLayers
        let currentCode = ticketCode, draftRoute = currentRoute
        let passenger = useLocalPassenger ? localPassenger : nil
        var remembered = model.batchNumbers
        let currentNumbers = PostcardBatchNumbers(top: template.ticketNumber,
                                                 manualBottom: template.linksNumbers ? nil : template.manualSerial)
        if remembered[rides[index].id] != currentNumbers {
            for ride in rides.dropFirst(index + 1) { remembered.removeValue(forKey: ride.id) }
        }
        let target = newArchiveURL(count: rides.count)
        albumMessage = ""
        running = Task { @MainActor in
            var additions: [URL] = []
            var activeRow = 0
            defer { running = nil; progress = "" }
            do {
                let writer = zipOnly ? try PostcardZip(at: target) : nil
                let directory = zipOnly ? nil : try albumDirectory()
                var next = PostcardBatchNumbers(top: "R000000", manualBottom: nil)
                for (position, ride) in rides.enumerated() {
                    activeRow = position
                    progress = "\(zipOnly ? "打包" : "收藏") \(position + 1) / \(rides.count)"
                    try Task.checkCancellation()
                    var value: RailwayPostcardTicket
                    if position == index {
                        value = template
                    } else {
                        value = .forJourney(ride)
                        value.selectKind(template.kind)
                        value.usage = template.usage
                        value.customUsage = template.customUsage
                        value.framed = template.framed; value.stripe = template.stripe
                        value.fullTicketQR = template.fullTicketQR
                        value.back = template.back; value.backText = template.backText
                        value.named = template.named
                        value.notice = template.notice; value.secondNotice = template.secondNotice
                        let numbers = remembered[ride.id] ?? next
                        value.ticketNumber = numbers.top
                        value.linkNumbers(numbers.manualBottom == nil)
                        value.manualSerial = numbers.manualBottom ?? ""
                        value.seatClass = ""; value.coachNumber = ""; value.seatNumber = ""
                        value.applyPassport(ride.ticket)
                    }
                    next = PostcardBatchNumbers(top: value.ticketNumber,
                                                manualBottom: value.linksNumbers ? nil : value.manualSerial).next
                    let track: RailTrackJourney?
                    if selectedStyle.usesTicketStock {
                        guard [ride.train, ride.date, ride.from, ride.to].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                        else { throw DataError.invalid("请补全日期、车次和起讫站。") }
                        track = position == index ? draftRoute : nil
                    } else if position == index, let draftRoute {
                        track = draftRoute
                    } else {
                        track = try await model.passengerRoute(ride)
                    }
                    try Task.checkCancellation()
                    let data = try autoreleasepool {
                        try render(.png, style: selectedStyle, ride: ride, caption: selectedCaption, route: track,
                                   ticket: value.withDefaultPassenger(passenger), layers: layers,
                                   code: position == index ? currentCode : nil)
                    }
                    let stem = TicketText.postcardName(style: selectedStyle, date: value.date,
                                                      train: ride.train, from: ride.from, to: ride.to)
                    if let writer { try await writer.append(stem: stem, png: data) }
                    if let directory { additions.append(try collect(data, stem: stem, directory: directory)) }
                    await Task.yield()
                }
                try Task.checkCancellation()
                if let writer {
                    try await writer.finish()
                    lastArchiveURL = target
                    batchArchive = AlbumArchive(url: target, count: rides.count)
                } else { albumMessage = "已将 \(additions.count) 张明信片存入本机合集。" }
            } catch {
                // Only URLs created by this operation are eligible for rollback.
                var retained = 0
                for url in additions {
                    do { try FileManager.default.removeItem(at: url) } catch { retained += 1 }
                }
                let ride = rides[activeRow]
                albumMessage = error is CancellationError ? "已取消。" :
                    "第 \(activeRow + 1) 张（\(ride.date) \(ride.train)）未完成：\(error.localizedDescription)"
                if retained > 0 { albumMessage += " 合集中仍有 \(retained) 张本次生成的图片。" }
            }
        }
    }

    private func render(_ selected: PostcardOutput, style: PostcardStyle, ride: RailJourney, caption: String,
                        route: RailTrackJourney?, ticket: RailwayPostcardTicket, layers: PostcardMapLayers,
                        code: CGImage?) throws -> Data {
        let renderer = ImageRenderer(
            content: TicketPostcardArt(
                style: style,
                journey: ride,
                caption: caption,
                legs: route?.legs,
                referenceLegs: route?.referenceLegs ?? [],
                stations: route?.stations ?? [],
                ticket: ticket,
                mapLayers: layers,
                shareCode: code
            )
            .frame(width: 760, height: 440)
            .environment(\.colorScheme, .light)
        )
        renderer.scale = 2

        guard let cgImage = renderer.cgImage else { throw DataError.invalid("图片生成失败") }
        let w = Int((Double(cgImage.height) * 85.6 / 54).rounded())
        let crop = CGRect(x:(cgImage.width-w)/2,y:0,width:w,height:cgImage.height)
        let image = style.usesTicketStock ? (cgImage.cropping(to:crop) ?? cgImage) : cgImage
        return try selected.encode(image)
    }

    @discardableResult private func export(_ selected: PostcardOutput, toAlbum: Bool = false) -> Bool {
        guard canExport else { error = "请先完成实际乘车区间匹配"; return false }
        do {
            let data = try render(selected, style: style, ride: journey, caption: caption, route: currentRoute,
                                  ticket: printedTicket, layers: mapLayers, code: ticketCode)
            if toAlbum {
                _ = try collect(data, stem: postcardName, directory: albumDirectory())
                albumMessage = "已收藏，可在本机明信片合集中查看。"
                return true
            }
            output = PostcardDocument(data)
            format = selected
            error = nil
            exporting = true
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

struct PostcardTicketEditor: View {
    @Binding var ticket: RailwayPostcardTicket
    let origin: String
    let showUsage: Bool
    let redStock: Bool
    let showInvoice: Bool
    @State private var seatSearch = ""

    private func choices(_ title: String, values: [String], field: Binding<String>, apply: ((String) -> Void)? = nil) -> some View {
        HStack(spacing: 3) {
            TextField(title, text: field).onSubmit { if values.contains(field.wrappedValue) { apply?(field.wrappedValue) } }
            Menu {
                ForEach(values, id: \.self) { value in
                    Button(value) { if let apply { apply(value) } else { field.wrappedValue = value } }
                }
            } label: { Image(systemName: "chevron.down.circle") }
            .menuStyle(.borderlessButton)
            .fixedSize().accessibilityLabel("选择\(title)")
        }
    }

    /// 两列表单行：标签在左、输入在右；窄屏时 Grid 仍保持对齐。
    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            content()
        }
    }

    private var seatSummary: String {
        [ticket.seatClass,
         ticket.printedPlace,
         ticket.fare.isEmpty ? "" : "¥\(ticket.printedFare)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var passengerSummary: String {
        guard ticket.named else { return "非实名" }
        let name = ticket.passengerName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "本人信息或留空" : name
    }
    private var numberSummary: String {
        let serial = ticket.serialNumber
        return [ticket.ticketNumber, serial.isEmpty ? "下票号待补" : serial].joined(separator: " · ")
            + (ticket.printStationChoices.count > 1 ? " · 站码待核对" : "")
    }
    private var textSummary: String {
        let usage = ticket.usageText
        return [showUsage ? ticket.kind.rawValue : "", usage, ticket.back ? "背面" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var invoiceSummary: String {
        let buyer = ticket.buyerName.trimmingCharacters(in: .whitespaces)
        return [ticket.printedInvoiceDate, buyer.isEmpty ? "个人" : buyer].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.s) {
            FieldGroup("座位与票价", summary: seatSummary) {
                Grid(alignment: .leading, horizontalSpacing: AtlasMetrics.m, verticalSpacing: AtlasMetrics.s) {
                    row("席别") { choices("席别", values: RailwayPostcardTicket.classes, field: $ticket.seatClass) { ticket.selectClass($0) } }
                    row("车厢") { choices("车厢", values: RailwayPostcardTicket.coaches, field: $ticket.coachNumber) }
                    row("座位") { choices("座位或铺位", values: RailwayPostcardTicket.seats(for: ticket.seatClass), field: $ticket.seatNumber) }
                    row("票价") { TextField("699.00", text: $ticket.fare) }
                    row("检票") { TextField("可留空，如 1A2A", text: $ticket.checkNumber) }
                }
                TextField("搜索席别、简称或拼音，如高包、YW", text: $seatSearch)
                if !seatSearch.trimmingCharacters(in: .whitespaces).isEmpty {
                    let matches = PaperCatalog.matches(seatSearch)
                    if matches.isEmpty {
                        Button("采用自填席别「\(seatSearch)」") { ticket.selectClass(seatSearch); seatSearch = "" }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], alignment: .leading) {
                            ForEach(matches, id: \.[1]) { row in
                                Button(row[1]) { ticket.selectClass(row[1]); seatSearch = "" }
                            }
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: AtlasMetrics.s) {
                    Text("标记").foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38))], alignment: .leading, spacing: 5) {
                        ForEach(ticket.availableMarks, id: \.self) { mark in
                            Toggle(mark, isOn: Binding(get: { ticket.marks.contains(mark) }, set: { selected in
                                if selected { ticket.marks.insert(mark) } else { ticket.marks.remove(mark) }
                            })).toggleStyle(.button)
                        }
                    }
                }
                TextField("其他标记（可留空）", text: $ticket.customMark)
            }

            FieldGroup("乘车人", summary: passengerSummary) {
                Toggle("实名票", isOn: $ticket.named)
                if ticket.named {
                    Grid(alignment: .leading, horizontalSpacing: AtlasMetrics.m, verticalSpacing: AtlasMetrics.s) {
                        row("姓名") { TextField("留空则用本人信息", text: $ticket.passengerName) }
                        row("证件号") { TextField("可留空，票面自动脱敏", text: $ticket.identityNumber) }
                        row("证件类型") {
                            Picker("证件类型", selection: $ticket.document) {
                                Text("不印类型").tag(""); Text("JM 居民身份证").tag("JM"); Text("HZ 护照").tag("HZ"); Text("其他证件").tag("other")
                            }.labelsHidden()
                        }
                        if ticket.document == "HZ" { row("地区码") { TextField("可留空", text: $ticket.region) } }
                    }
                }
                Button("随机乘车人和证件", systemImage: "dice") { ticket.randomizePassenger() }
                    .buttonStyle(.borderless)
            }

            FieldGroup("票号", summary: numberSummary) {
                Grid(alignment: .leading, horizontalSpacing: AtlasMetrics.m, verticalSpacing: AtlasMetrics.s) {
                    row("组号") { TextField("可留空，1–4 位字母数字", text: $ticket.groupNumber) }
                    row("上票号") { TextField("R000000", text: $ticket.ticketNumber) }
                    row("下票号") {
                        if ticket.linksNumbers {
                            Text(ticket.serialNumber.isEmpty ? "请检查下票号组成" : ticket.serialNumber)
                                .font(.body.monospacedDigit()).textSelection(.enabled)
                        } else { TextField("手填下票号", text: $ticket.manualSerial) }
                    }
                    row("发售处") { TextField(ticket.printedIssuer.isEmpty ? "默认随出票站" : ticket.printedIssuer, text: $ticket.issuer) }
                }
                Toggle("下票号末七位跟随上票号", isOn: Binding(get: { ticket.linksNumbers }, set: { ticket.linkNumbers($0) }))
                if ticket.linksNumbers {
                    Toggle("使用完整上票号作为后缀", isOn: $ticket.fullSuffix)
                DisclosureGroup("下票号组成") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("出票站").foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                TextField("默认为出发站", text: Binding(get: { ticket.printStationName },
                                    set: { ticket.setPrintStation($0) }))
                                if !ticket.printStationFollowsOrigin {
                                    Button("随出发站", systemImage: "arrow.uturn.backward") { ticket.setPrintStation(origin, followsOrigin: true) }
                                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                                        .disabled(origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                        .help("恢复使用乘车出发站")
                                }
                            }
                        }
                        GridRow {
                            Text("1–5 站码").foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                TextField("五位", text: Binding(get: { ticket.printStationCode },
                                    set: { ticket.printStationCode = $0; ticket.printStationHint = "" }))
                                    .frame(maxWidth: 90)
                                if ticket.printStationChoices.count > 1 {
                                    Picker("站码", selection: Binding(get: { ticket.printStationCode },
                                        set: { ticket.choosePrintStationCode($0) })) {
                                        ForEach(ticket.printStationChoices, id: \.self) { Text($0).tag($0) }
                                    }.labelsHidden().fixedSize()
                                }
                            }
                        }
                        GridRow {
                            Text("6–10 售票").foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                TextField("五位", text: Binding(get: { ticket.middleCode },
                                    set: { ticket.middleCode = $0; ticket.middleCodeEdited = true }))
                                    .frame(maxWidth: 90)
                                Text(TicketSaleCode.describe(ticket.middleCode)).foregroundStyle(.secondary)
                                Button("重新随机", systemImage: "dice") {
                                    ticket.middleCodeEdited = false
                                    ticket.middleCode = TicketSaleCode.generate(seed: UUID().uuidString, agency: ticket.issuer.contains("代售"))
                                }.labelStyle(.iconOnly).buttonStyle(.borderless).help("在公开编号区段内重新随机")
                            }
                        }
                        GridRow {
                            Text("11–14 日期").foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                TextField("发售日 YYYY-MM-DD", text: $ticket.issueDate)
                                TextField("或原票 MMDD", text: $ticket.dateCode).frame(maxWidth: 110)
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        if !ticket.printStationHint.isEmpty {
                            Text(ticket.printStationHint).foregroundStyle(.secondary)
                        }
                        if let message = ticket.serialValidationMessage {
                            Text(message).foregroundStyle(.red)
                        }
                        Spacer()
                        HelpBubble(text: "前五位按出票站查站码（Wikidata TMIS，CC0）；同名多码时可改选，选择会记住。第 6–7 位为售票方式，第 8–10 位为窗口号：据 2015 年上海铁路警方的说明，00–09 车站发售、10–19 预约预订、20–29 代售、30–39 自动售票，窗口 001–200 为售票窗口。来源只公布区段，本工具在这些区段内随机，同一行程保持不变。第 11–14 位为财收结账月日，未填时用发售日，再无则用乘车日。")
                    }
                    .font(.caption)
                }
                }
                Button("随机上下票号", systemImage: "dice") { ticket.randomizeNumbers() }
                    .buttonStyle(.borderless)
            }

            FieldGroup("票面文字", summary: textSummary) {
                Grid(alignment: .leading, horizontalSpacing: AtlasMetrics.m, verticalSpacing: AtlasMetrics.s) {
                    if showUsage {
                        row("票种") {
                            Picker("票种", selection: Binding(get: { ticket.kind }, set: { ticket.selectKind($0) })) {
                                ForEach(RailwayPostcardTicket.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden()
                        }
                        row("票面") {
                            Picker("票面", selection: $ticket.back) { Text("正面").tag(false); Text("背面").tag(true) }
                                .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        row("用语") {
                            Picker("票面用语", selection: Binding(get: { ticket.usage }, set: { ticket.selectUsage($0) })) {
                                ForEach(RailwayPostcardTicket.Usage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden()
                        }
                        if ticket.usage == .custom { row("自定义") { TextField("可留空", text: $ticket.customUsage) } }
                    }
                    row("日期") { TextField("YYYY-MM-DD", text: $ticket.date) }
                    row("时间") { TextField("HH:mm", text: $ticket.departureTime) }
                    row("出发拼音") { TextField("Beijing", text: $ticket.originLatin) }
                    row("到达拼音") { TextField("Shanghai", text: $ticket.destinationLatin) }
                    row("径路") { TextField("出发站 → 到达站", text: $ticket.route) }
                    row("事由") { TextField("如客快，可留空", text: $ticket.purpose) }
                    row("签证") { TextField("始发改签、变更到站等注记", text: $ticket.visa) }
                    if ticket.kind == .through {
                        row("加快等级") { TextField("如普客、特快", text: $ticket.acceleration) }
                        row("经由") { TextField("经由路线简写", text: $ticket.via) }
                        row("终到站") { TextField("终到站", text: $ticket.finalStation) }
                        row("有效期") { TextField("如 3", text: $ticket.validity) }
                    }
                    row("提示") { TextField("第一行说明", text: $ticket.notice) }
                    row("") { TextField("第二行说明", text: $ticket.secondNotice) }
                }
                if showUsage {
                    HStack {
                        Menu("说明预设") {
                            ForEach(Array(["经典两行", "遗失不补", "琼州海峡提示"].enumerated()), id: \.offset) { i, title in
                                Button(title) { ticket.notice = RailwayPostcardTicket.notices[i][0]; ticket.secondNotice = RailwayPostcardTicket.notices[i][1]; ticket.framed = i != 2 }
                            }
                        }.fixedSize()
                        Toggle("说明加虚线框", isOn: $ticket.framed)
                    }
                    if ticket.back {
                        TextField("背面须知（留空采用预设）", text: $ticket.backText, axis: .vertical)
                        if redStock { Toggle("背面磁条", isOn: $ticket.stripe) }
                    }
                }
            }

            if showInvoice {
                FieldGroup("电子发票", summary: invoiceSummary) {
                    Grid(alignment: .leading, horizontalSpacing: AtlasMetrics.m, verticalSpacing: AtlasMetrics.s) {
                        row("发票号码") { TextField("20 位数字，留空自动生成", text: $ticket.invoiceNumber) }
                        row("开票日期") { TextField("YYYY-MM-DD，留空用乘车日期", text: $ticket.invoiceDate) }
                        row("购买方") { TextField("个人", text: $ticket.buyerName) }
                        row("信用代码") { TextField("统一社会信用代码，可留空", text: $ticket.buyerTaxID) }
                        row("原发票号码") { TextField("红字发票才填", text: $ticket.originalInvoiceNumber) }
                        row("提示") { TextField("留空使用样张声明", text: $ticket.invoiceNote) }
                    }
                    if let message = ticket.invoiceValidationMessage {
                        Text(message).foregroundStyle(.red)
                    }
                    Text("发票号码 20 位：年度后两位＋行政区划两位＋开具渠道一位＋15 位顺序码。电子客票号和顺序码由票号稳定生成，只用于收藏样张。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .textFieldStyle(.roundedBorder)
    }
}

/// 折叠的字段组：标题行右侧显示当前值，不展开也能核对。
struct FieldGroup<Content: View>: View {
    let title: String
    let summary: String
    @ViewBuilder var content: () -> Content
    @State private var expanded = false

    init(_ title: String, summary: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.summary = summary; self.content = content
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: AtlasMetrics.s) { content() }
                .padding(.top, AtlasMetrics.s)
        } label: {
            HStack(spacing: AtlasMetrics.s) {
                Text(title).fontWeight(.medium).foregroundStyle(.primary)
                Spacer(minLength: AtlasMetrics.s)
                Text(summary).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .contentShape(Rectangle())
            #if os(macOS)
            .onTapGesture { withAnimation(.snappy(duration: 0.18)) { expanded.toggle() } }
            #endif
        }
        .padding(.horizontal, AtlasMetrics.m).padding(.vertical, AtlasMetrics.s)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct TicketPostcardArt: View {
    let style: PostcardStyle
    let journey: RailJourney
    let caption: String
    let legs: [[Coordinate]]?
    let referenceLegs: [[Coordinate]]
    var stations: [String] = []
    let ticket: RailwayPostcardTicket
    let mapLayers: PostcardMapLayers
    let shareCode: CGImage?

    init(
        style: PostcardStyle,
        journey: RailJourney,
        caption: String,
        legs: [[Coordinate]]?,
        referenceLegs: [[Coordinate]] = [],
        stations: [String] = [],
        ticket: RailwayPostcardTicket? = nil,
        mapLayers: PostcardMapLayers = .standard,
        shareCode: CGImage? = nil
    ) {
        self.style = style
        self.journey = journey
        self.caption = caption
        self.legs = legs
        self.referenceLegs = referenceLegs
        self.stations = stations
        self.ticket = ticket ?? .forJourney(journey)
        self.mapLayers = mapLayers
        self.shareCode = shareCode
    }

    private func routeMap(
        _ legs: [[Coordinate]],
        ink: Color,
        paper: Color,
        layers: PostcardMapLayers? = nil
    ) -> some View {
        PostcardRouteMap(
            legs: legs,
            referenceLegs: mapLayers.contains(.trainContext) ? referenceLegs : [],
            from: journey.from,
            to: journey.to,
            ink: ink,
            paper: paper,
            stations: stations,
            layers: layers ?? mapLayers
        )
    }

    private var red: Bool {
        [.red, .paper, .redReplica, .voucherReplica].contains(style)
    }

    private var ink: Color {
        red
            ? Color(red: 0.23, green: 0.13, blue: 0.13)
            : Color(red: 0.09, green: 0.19, blue: 0.27)
    }

    private var accent: Color {
        red
            ? Color(red: 0.66, green: 0.18, blue: 0.22)
            : Color(red: 0.12, green: 0.38, blue: 0.57)
    }

    private var paper: Color {
        red
            ? Color(red: 0.98, green: 0.83, blue: 0.79)
            : Color(red: 0.77, green: 0.88, blue: 0.94)
    }

    var body: some View {
        Group {
            switch style {
            case .stockBlue, .stockRed, .stockReceipt:
                ReferenceTicketFace(blue:style != .stockRed, receipt:style == .stockReceipt,
                                    ticket:ticket, journey:journey, shareCode:shareCode)
            case .redReplica:
                replicaTicket(theme: .red)
            case .blueReplica:
                replicaTicket(theme: .blue)
            case .voucherReplica:
                reimbursementVoucher
            case .map, .night, .inkMap:
                mapCard
            case .paper, .magnetic, .voucher:
                keepsakeTicket
            case .red, .blue:
                classicTicket
            }
        }
        .frame(width: 760, height: 440)
        .clipped()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func replicaTicket(theme: TicketReplicaTheme) -> some View {
        ZStack {
            theme.paper
            TicketPaperTexture(color: theme.accent)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(TicketText.displayed(ticket.ticketNumber, placeholder: "A000000"))
                        .font(TicketTypography.digits(25))
                        .foregroundStyle(theme.ticketNumber)
                    Spacer()
                    Text("检票：\(TicketText.displayed(ticket.checkNumber, placeholder: "样张"))")
                        .font(TicketTypography.chinese(.blue, size: 17))
                        .foregroundStyle(theme.ink)
                }

                HStack(alignment: .bottom, spacing: 14) {
                    officialStation(
                        journey.from,
                        latin: ticket.originLatin,
                        theme: theme,
                        alignment: .leading
                    )
                    VStack(spacing: 3) {
                        Text(TicketText.displayed(journey.train, placeholder: "车次"))
                            .font(TicketTypography.digits(31))
                            .foregroundStyle(theme.ink)
                            .underline()
                        Text("次")
                            .font(TicketTypography.chinese(.blue, size: 13))
                            .foregroundStyle(theme.ink)
                    }
                    .frame(width: 125)
                    officialStation(
                        journey.to,
                        latin: ticket.destinationLatin,
                        theme: theme,
                        alignment: .trailing
                    )
                }
                .padding(.top, 10)

                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(TicketText.displayed(ticket.date, placeholder: "日期待填"))
                    Text(TicketText.displayed(ticket.departureTime, placeholder: "时间待填") + " 开")
                    Spacer()
                    Text(TicketText.displayed(ticket.printedFare, placeholder: "0.00") + " 元")
                }
                .font(TicketTypography.digits(21))
                .foregroundStyle(theme.ink)
                .padding(.top, 12)

                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    Text(TicketText.displayed(ticket.ticketMark, placeholder: "成人"))
                    Text(TicketText.displayed(ticket.seatClass, placeholder: "二等座"))
                    Text(ticket.printedPlace)
                    Spacer()
                }
                .font(TicketTypography.chinese(.blue, size: 18))
                .foregroundStyle(theme.ink)
                .padding(.top, 5)

                Rectangle()
                    .fill(theme.accent.opacity(0.34))
                    .frame(height: 1)
                    .padding(.top, 13)

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(TicketText.displayed(ticket.notice, placeholder: "仅供收藏使用"))
                            .font(TicketTypography.chinese(.red, size: 17))
                        Text([ticket.maskedID,ticket.shownPassenger].filter { !$0.isEmpty }.joined(separator:"　"))
                            .font(TicketTypography.digits(15))
                            .lineLimit(1)
                        Text("票面径路　\(TicketText.displayed(ticket.route, placeholder: "出发站 → 到达站"))")
                            .font(TicketTypography.chinese(.blue, size: 14))
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    DecorativeTicketCode(tint: theme.accent)
                        .frame(width: 74, height: 74)
                }
                .padding(.top, 10)

                if let legs {
                    routeMap(legs, ink: theme.ink, paper: theme.paper)
                        .frame(height: 66)
                        .padding(.top, 4)
                }

                Spacer(minLength: 2)

                HStack {
                    Text("铁路旅客车票纪念样张")
                    Spacer()
                    Text(TicketText.displayed(ticket.serialNumber, placeholder: "ATLAS-SAMPLE"))
                        .font(TicketTypography.digits(11))
                }
                .font(TicketTypography.chinese(.blue, size: 12))
                .foregroundStyle(theme.ink.opacity(0.72))
            }
            .padding(.horizontal, 31)
            .padding(.vertical, 20)
        }
        .overlay(Rectangle().stroke(theme.accent.opacity(0.72), lineWidth: 1.4))
        .foregroundStyle(theme.ink)
    }

    private func officialStation(
        _ value: String,
        latin: String,
        theme: TicketReplicaTheme,
        alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(TicketText.displayed(value, placeholder: "车站"))
                .font(TicketTypography.chinese(.blue, size: 37))
                .lineLimit(1)
                .minimumScaleFactor(0.45)
            Text(TicketText.displayed(latin, placeholder: "Station"))
                .font(TicketTypography.latin(13))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    private var reimbursementVoucher: some View {
        let teal = Color(red: 0.20, green: 0.46, blue: 0.49)
        let ink = Color(red: 0.10, green: 0.14, blue: 0.15)
        let sealRed = Color(red: 0.76, green: 0.10, blue: 0.12)
        let amounts = ticket.invoiceAmounts
        let note = ticket.invoiceNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let hint = note.isEmpty ? "本样张仅作旅程收藏，不是铁路电子发票，不能用于报销。" : note
        let original = ticket.originalInvoiceNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let buyer = ticket.buyerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let taxID = ticket.buyerTaxID.trimmingCharacters(in: .whitespacesAndNewlines)
        let from = ticketInvoiceStation(journey.from, placeholder: "出发站")
        let to = ticketInvoiceStation(journey.to, placeholder: "到达站")
        let originalLine = !original.isEmpty
            ? "原发票号码：\(original)"
            : ticket.kind == .through && !(ticket.via.isEmpty && ticket.finalStation.isEmpty)
                ? [ticket.throughLine1, ticket.throughLine2].filter { !$0.isEmpty }.joined(separator: "　")
                : "原票信息：—"
        return ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color(red: 0.88, green: 0.96, blue: 0.97), Color(red: 0.80, green: 0.91, blue: 0.93)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            TicketPaperTexture(color: teal)
            RoundedRectangle(cornerRadius: 3)
                .stroke(teal.opacity(0.62), lineWidth: 1.1)
                .frame(width: 740, height: 420)
                .position(x: 380, y: 220)

            invoiceSampleSeal(sealRed)
                .position(x: 380, y: 55)
            Text("电子发票（铁路电子客票）")
                .font(TicketTypography.chinese(.voucherReplica, size: 25))
                .foregroundStyle(ink)
                .position(x: 380, y: 34)

            invoiceInk("发票号码：" + ticket.printedInvoiceNumber, 44, 78, 340, 13, colour: ink, mono: true)
            invoiceInk("开票日期：" + ticket.printedInvoiceDate, 462, 78, 252, 13, colour: ink, align: .trailing)

            RoundedRectangle(cornerRadius: 2)
                .stroke(teal.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
                .frame(width: 556, height: 228)
                .position(x: 324, y: 214)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.white.opacity(0.16))
                .frame(width: 556, height: 228)
                .position(x: 324, y: 214)

            HStack(spacing: 7) {
                Text(TicketText.displayed(journey.train, placeholder: "车次"))
                    .font(TicketTypography.digits(23))
                Text("次").font(TicketTypography.chinese(.blue, size: 11))
                Text(from)
                    .font(TicketTypography.chinese(.voucherReplica, size: 21))
                    .lineLimit(1).minimumScaleFactor(0.55)
                Text("→").font(TicketTypography.chinese(.blue, size: 14))
                Text(to)
                    .font(TicketTypography.chinese(.voucherReplica, size: 21))
                    .lineLimit(1).minimumScaleFactor(0.55)
            }
            .frame(width: 548, height: 34, alignment: .leading)
            .position(x: 320, y: 122)

            HStack(spacing: 14) {
                Text(TicketText.displayed(ticket.date.isEmpty ? journey.date : ticket.date, placeholder: "乘车日期"))
                Text(TicketText.displayed(ticket.departureTime.isEmpty ? journey.departure : ticket.departureTime, placeholder: "时间") + " 开")
                Text(TicketText.displayed(ticket.seatClass, placeholder: "席别"))
                Text(ticket.printedPlace)
                Spacer(minLength: 0)
            }
            .font(TicketTypography.chinese(.blue, size: 14))
            .frame(width: 548, height: 26, alignment: .leading)
            .position(x: 320, y: 162)

            HStack(spacing: 16) {
                Text("票价 ¥" + TicketText.displayed(ticket.printedFare, placeholder: "0.00"))
                if let amounts {
                    Text("金额 ¥" + amounts.net)
                    Text("税率 9%")
                    Text("税额 ¥" + amounts.tax)
                }
                Text("价税合计 ¥" + TicketText.displayed(ticket.printedFare, placeholder: "0.00"))
                Spacer(minLength: 0)
            }
            .font(TicketTypography.digits(12.5))
            .frame(width: 548, height: 24, alignment: .leading)
            .position(x: 320, y: 196)

            HStack(spacing: 18) {
                Text("乘车人：" + TicketText.displayed(ticket.shownPassenger, placeholder: "样张旅客"))
                Text("身份证件号：" + TicketText.displayed(ticket.maskedID, placeholder: "不填则不印"))
                Spacer(minLength: 0)
            }
            .font(TicketTypography.chinese(.blue, size: 12.5))
            .frame(width: 548, height: 24, alignment: .leading)
            .position(x: 320, y: 230)

            Text(originalLine)
                .font(TicketTypography.chinese(.blue, size: 11.5))
                .foregroundStyle(ink.opacity(0.86))
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 548, height: 22, alignment: .leading)
                .position(x: 320, y: 262)

            invoiceInk("电子客票号：" + ticket.printedElectronicTicketNumber, 48, 304, 242, 9.5, colour: ink, mono: true)
            invoiceInk("标识信息区：铁路电子客票", 300, 304, 152, 9.5, colour: ink)
            invoiceInk("原发票号码：" + (original.isEmpty ? "—" : original), 462, 304, 136, 9, colour: ink, align: .trailing)

            if let code = PostcardRouteShare.ticketCode(ticket.invoiceQRText(for: journey)) {
                Image(decorative: code, scale: 1).interpolation(.none).resizable()
                    .frame(width: 110, height: 110)
                    .position(x: 662, y: 197)
            } else {
                invoiceInk("文字过长，无法编码", 612, 197, 98, 9, colour: sealRed, align: .center)
            }

            Rectangle().fill(teal.opacity(0.16)).frame(width: 740, height: 30).position(x: 380, y: 351)
            invoiceInk("购买方名称：" + (buyer.isEmpty ? "个人" : buyer), 46, 351, 360, 12, colour: ink)
            invoiceInk("统一社会信用代码：" + (taxID.isEmpty ? "—" : taxID), 412, 351, 302, 12, colour: ink, align: .trailing)

            RoundedRectangle(cornerRadius: 2)
                .stroke(teal.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
                .frame(width: 668, height: 46)
                .position(x: 380, y: 398)
            Text(hint)
                .font(TicketTypography.chinese(.blue, size: 11))
                .foregroundStyle(ink.opacity(0.82))
                .lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
                .frame(width: 640, height: 40)
                .position(x: 380, y: 398)
        }
        .foregroundStyle(ink)
    }

    private func ticketInvoiceStation(_ value: String, placeholder: String) -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return placeholder }
        return name.hasSuffix("站") ? name : name + "站"
    }

    private func invoiceSampleSeal(_ colour: Color) -> some View {
        ZStack {
            Ellipse().stroke(colour.opacity(0.70), lineWidth: 1.4).frame(width: 92, height: 42)
            VStack(spacing: 0) {
                Text("纪念样张").font(.system(size: 9, weight: .bold)).tracking(2)
                Text("不具报销效力").font(.system(size: 5.5)).tracking(1)
            }.foregroundStyle(colour.opacity(0.78))
        }
        .accessibilityLabel("纪念样张印章")
    }

    private func invoiceInk(
        _ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat,
        colour: Color, align: Alignment = .leading, mono: Bool = false
    ) -> some View {
        Text(text)
            .font(mono ? TicketTypography.digits(size) : TicketTypography.chinese(.blue, size: size))
            .foregroundStyle(colour)
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: width, height: size * 1.5, alignment: align)
            .position(x: x + width / 2, y: y)
    }

    private var keepsakeTicket: some View {
        ZStack {
            LinearGradient(
                colors: [paper, .white.opacity(0.8), paper],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            TicketPaperTexture(color: accent)

            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(style == .voucher ? "铁路电子客票 · 报销凭证纪念版" : "铁路旅客车票")
                        .font(TicketTypography.chinese(style, size: 22))
                    Spacer()
                    Text("留　念")
                        .font(TicketTypography.chinese(style, size: 18))
                        .foregroundStyle(accent)
                }

                HStack {
                    Text(TicketText.displayed(journey.from, placeholder: "出发站"))
                        .font(TicketTypography.chinese(style, size: 35))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    VStack(spacing: 2) {
                        Text(TicketText.displayed(journey.train, placeholder: "车次"))
                            .font(TicketTypography.digits(24))
                        Text("⟶")
                    }
                    .frame(width: 110)
                    Text(TicketText.displayed(journey.to, placeholder: "到达站"))
                        .font(TicketTypography.chinese(style, size: 35))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }

                HStack(spacing: 18) {
                    Text(TicketText.displayed(ticket.date, placeholder: "日期待填"))
                    Text(TicketText.displayed(ticket.departureTime, placeholder: "时间待填") + " 开")
                    Text("¥\(TicketText.displayed(ticket.printedFare, placeholder: "0.00"))")
                    Spacer()
                    Text(TicketText.displayed(ticket.seatClass, placeholder: "二等座"))
                }
                .font(TicketTypography.digits(17))

                Divider()

                HStack(alignment: .top, spacing: 14) {
                    if let legs {
                        routeMap(legs, ink: accent, paper: paper)
                            .frame(width: 205, height: 88)
                    } else {
                        Text("乘车路线待匹配")
                            .font(TicketTypography.chinese(style, size: 15))
                            .frame(width: 205, height: 88)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(caption.isEmpty ? "一路山河，一程记忆。" : String(caption.prefix(100)))
                            .font(TicketTypography.chinese(style, size: 18))
                            .lineLimit(2)
                        Text([ticket.shownPassenger,ticket.printedPlace].filter { !$0.isEmpty }.joined(separator:" · "))
                            .font(TicketTypography.chinese(style, size: 13))
                            .lineLimit(1)
                        Text(TicketText.displayed(ticket.route, placeholder: "出发站 → 到达站"))
                            .font(TicketTypography.chinese(style, size: 13))
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)

                HStack {
                    Spacer()
                    Text(TicketText.displayed(ticket.serialNumber, placeholder: "ATLAS-SAMPLE"))
                        .font(TicketTypography.digits(10))
                }
                .font(.system(size: 11))
                .foregroundStyle(ink.opacity(0.68))
            }
            .padding(.horizontal, 38)
            .padding(.vertical, 25)
        }
        .foregroundStyle(ink)
    }

    private var classicTicket: some View {
        ZStack {
            paper
            TicketPaperTexture(color: accent, opacity: 0.48)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("RAILWAY ATLAS")
                        .font(TicketTypography.digits(15))
                        .tracking(2)
                        .foregroundStyle(accent)
                    Spacer()
                    Text("铁 道 漫 游")
                        .font(TicketTypography.chinese(style, size: 17))
                        .foregroundStyle(accent)
                }

                HStack(spacing: 16) {
                    station(journey.from.isEmpty ? "出发站" : journey.from)
                    VStack(spacing: 7) {
                        Text(journey.train.isEmpty ? "车次" : String(journey.train.prefix(20)))
                            .font(TicketTypography.digits(24))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 30, weight: .light))
                    }
                    .frame(width: 140)
                    station(journey.to.isEmpty ? "到达站" : journey.to)
                }
                .padding(.top, 34)

                HStack(spacing: 18) {
                    Text(TicketText.displayed(ticket.date, placeholder: "日期待填写"))
                    Text(TicketText.displayed(ticket.departureTime, placeholder: "时间待填写") + " 开")
                    Text("¥\(TicketText.displayed(ticket.printedFare, placeholder: "0.00"))")
                    Spacer()
                    Text(TicketText.displayed(ticket.seatClass, placeholder: "二等座"))
                        .font(TicketTypography.chinese(style, size: 18))
                }
                .font(TicketTypography.digits(17))
                .padding(.top, 22)

                Rectangle()
                    .fill(accent.opacity(0.25))
                    .frame(height: 1)
                    .padding(.top, 16)

                HStack(spacing: 20) {
                    if let legs {
                        routeMap(legs, ink: accent, paper: paper)
                            .frame(width: 178, height: 116)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(caption.isEmpty ? "一路山河，一程记忆。" : String(caption.prefix(100)))
                            .font(TicketTypography.chinese(style, size: 19))
                            .lineLimit(2)
                        Text([ticket.shownPassenger,ticket.printedPlace].filter { !$0.isEmpty }.joined(separator:" · "))
                            .font(TicketTypography.chinese(style, size: 13))
                            .lineLimit(1)
                        Text(TicketText.displayed(ticket.route, placeholder: "乘车区间待填"))
                            .font(TicketTypography.chinese(style, size: 13))
                            .lineLimit(2)
                        Text(legs == nil ? "乘车路线待匹配" : "实际乘车径路 · \(CardGeography.credit)")
                            .font(.system(size: 10))
                            .foregroundStyle(ink.opacity(0.65))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 1) {
                        ForEach(["旅", "行", "纪", "念"], id: \.self) { glyph in
                            Text(glyph)
                                .font(TicketTypography.chinese(style, size: 15))
                                .fixedSize()
                                .frame(width: 22, height: 18)
                        }
                    }
                    .padding(10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(accent.opacity(0.7), lineWidth: 1.4)
                    )
                    .foregroundStyle(accent)
                    .rotationEffect(.degrees(-6))
                }
                .padding(.top, 4)

                Spacer(minLength: 8)

                HStack {
                    Spacer()
                    Text(TicketText.displayed(ticket.serialNumber, placeholder: "ATLAS-SAMPLE"))
                        .font(TicketTypography.digits(10))
                        .tracking(1)
                }
                .font(.system(size: 11))
                .foregroundStyle(ink.opacity(0.6))
            }
            .padding(30)
            .foregroundStyle(ink)
        }
        .overlay(Rectangle().stroke(accent.opacity(0.25), lineWidth: 1))
    }

    private func station(_ text: String) -> some View {
        Text(String(text.prefix(40)))
            .font(TicketTypography.chinese(style, size: 40))
            .lineLimit(1)
            .minimumScaleFactor(0.45)
            .frame(maxWidth: .infinity)
    }

    private var mapCard: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                style == .night
                    ? Color(red: 0.07, green: 0.14, blue: 0.24)
                    : style == .inkMap
                        ? Color(white: 0.18)
                        : Color(red: 0.07, green: 0.19, blue: 0.21)

                if let legs {
                    routeMap(
                        legs,
                        ink: style == .night ? .yellow : .white,
                        paper: Color(white: 0.15)
                    )
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
                    .padding(.bottom, 91)
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text(journey.train.isEmpty ? "乘车路线" : journey.train)
                        .font(TicketTypography.chinese(.blue, size: 34))
                    Text(legs == nil ? "路线待匹配" : "乘车 ━　国界 ━·━　省界 ···")
                        .font(.caption)
                }
                .foregroundStyle(.white)
                .padding(26)
            }
            .frame(width: 365)

            VStack(alignment: .leading, spacing: 17) {
                Text("POSTCARD / 铁道漫游")
                    .font(TicketTypography.digits(12))
                    .foregroundStyle(accent)
                Text("\(journey.from.isEmpty ? "出发站" : String(journey.from.prefix(40)))\n↓\n\(journey.to.isEmpty ? "到达站" : String(journey.to.prefix(40)))")
                    .font(TicketTypography.chinese(.red, size: 30))
                    .lineLimit(4)
                    .minimumScaleFactor(0.7)
                Text([
                    ticket.date,
                    journey.train,
                    ticket.departureTime,
                    ticket.seatClass
                ]
                .filter { !$0.isEmpty }
                .joined(separator: " · "))
                .font(TicketTypography.digits(13))
                .foregroundStyle(ink.opacity(0.7))
                Divider()
                Text(String(caption.prefix(100)))
                    .font(TicketTypography.chinese(.red, size: 20))
                    .lineLimit(3)
                Text(TicketText.displayed(ticket.route, placeholder: "出发站 → 到达站"))
                    .font(TicketTypography.chinese(.red, size: 13))
                    .lineLimit(2)
                Spacer()
                Text("\(CardGeography.credit)\n实际径路\n\(TicketText.displayed(ticket.serialNumber, placeholder: "ATLAS-SAMPLE"))")
                    .font(.system(size: 10))
                    .foregroundStyle(ink.opacity(0.6))
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.98, green: 0.96, blue: 0.91))
        .foregroundStyle(ink)
    }
}

private enum TicketReplicaTheme {
    case red
    case blue

    var paper: Color {
        switch self {
        case .red:
            Color(red: 0.98, green: 0.89, blue: 0.86)
        case .blue:
            Color(red: 0.79, green: 0.92, blue: 0.95)
        }
    }

    var accent: Color {
        switch self {
        case .red:
            Color(red: 0.72, green: 0.13, blue: 0.16)
        case .blue:
            Color(red: 0.04, green: 0.42, blue: 0.55)
        }
    }

    var ink: Color {
        switch self {
        case .red:
            Color(red: 0.16, green: 0.07, blue: 0.07)
        case .blue:
            Color(red: 0.03, green: 0.15, blue: 0.20)
        }
    }

    var ticketNumber: Color {
        switch self {
        case .red:
            .red
        case .blue:
            Color(red: 0.06, green: 0.32, blue: 0.44)
        }
    }
}

private struct TicketPaperTexture: View {
    let color: Color
    var opacity: Double = 0.13

    var body: some View {
        Canvas { context, size in
            for row in 0..<44 {
                var path = Path()
                for x in stride(from: 0, through: Int(size.width), by: 4) {
                    let y = Double(row) * 10
                        + sin(Double(x) / 26 + Double(row) / 3) * 5
                    let point = CGPoint(x: CGFloat(x), y: y)
                    if x == 0 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                }
                context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: 0.6)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct DecorativeTicketCode: View {
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2)
                .fill(.white.opacity(0.62))
            Canvas { context, size in
                let columns = 13
                let rows = 13
                let cell = min(size.width / CGFloat(columns), size.height / CGFloat(rows))
                for row in 0..<rows {
                    for column in 0..<columns {
                        let filled = ((row * 19 + column * 11 + row * column * 3) % 7) < 3
                        if filled {
                            let rect = CGRect(
                                x: CGFloat(column) * cell,
                                y: CGFloat(row) * cell,
                                width: cell * 0.75,
                                height: cell * 0.75
                            )
                            context.fill(Path(rect), with: .color(tint.opacity(0.85)))
                        }
                    }
                }
                var diagonal = Path()
                diagonal.move(to: CGPoint(x: 3, y: size.height - 3))
                diagonal.addLine(to: CGPoint(x: size.width - 3, y: 3))
                context.stroke(diagonal, with: .color(.white.opacity(0.9)), lineWidth: 2)
            }
            .padding(4)
            Text("非二维码")
                .font(TicketTypography.chinese(.blue, size: 8))
                .foregroundStyle(tint)
                .padding(2)
                .background(.white.opacity(0.82), in: Rectangle())
        }
        .overlay(Rectangle().stroke(tint.opacity(0.65), lineWidth: 1))
        .accessibilityLabel("不可识别的装饰码区域")
    }
}

private struct PostcardRouteMap: View {
    let legs: [[Coordinate]]
    let referenceLegs: [[Coordinate]]
    let from: String
    let to: String
    let ink: Color
    let paper: Color
    let stations: [String]
    let layers: PostcardMapLayers

    var body: some View {
        Canvas { context, size in
            guard let first = legs.first?.first, let last = legs.last?.last else { return }
            let points = legs.flatMap { $0 }
            guard !points.isEmpty else { return }

            let bounds = MapBounds(points: points + referenceLegs.flatMap { $0 })
            let center = bounds.center
            let cosine = max(0.1, cos(center.latitude * .pi / 180))
            let horizontalSpan = max(0.012, (bounds.east - bounds.west) * cosine)
            let verticalSpan = max(0.012, bounds.north - bounds.south)
            let scale = min(
                max(1, size.width) / horizontalSpan,
                max(1, size.height) / verticalSpan
            ) * 0.80
            guard scale.isFinite, scale > 0 else { return }

            func project(_ latitude: Double, _ longitude: Double) -> CGPoint {
                CGPoint(
                    x: size.width / 2 + (longitude - center.longitude) * cosine * scale,
                    y: size.height / 2 - (latitude - center.latitude) * scale
                )
            }

            func linePath(_ parts: [[CGPoint]]) -> Path {
                Path { output in
                    for part in parts {
                        guard let first = part.first else { continue }
                        output.move(to: first)
                        for point in part.dropFirst() {
                            output.addLine(to: point)
                        }
                    }
                }
            }

            func contourPath(_ runs: [CardGeography.Contours.Run]) -> Path {
                let halfLatitude = size.height / (2 * scale)
                let halfLongitude = size.width / (2 * scale * cosine)
                return linePath(runs.compactMap { run in
                    let box = run.bounds
                    guard box.count == 4,
                          box[0] <= center.latitude + halfLatitude,
                          box[2] >= center.latitude - halfLatitude,
                          box[1] <= center.longitude + halfLongitude,
                          box[3] >= center.longitude - halfLongitude else {
                        return nil
                    }
                    return run.points.map { project($0[0], $0[1]) }
                })
            }

            let screen = CGRect(origin: .zero, size: size)
            context.clip(to: Path(screen))
            let geography = CardGeography.shared
            let contours = CardGeography.Contours.shared

            if layers.contains(.nationalBoundaries), let contours {
                let national = contours.settled + contours.undelimited
                context.stroke(
                    contourPath(national),
                    with: .color(ink.opacity(0.62)),
                    style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])
                )
                context.stroke(
                    contourPath(contours.coastLines),
                    with: .color(ink.opacity(0.42)),
                    lineWidth: 0.75
                )
            }

            if layers.contains(.provinceBoundaries), let contours {
                context.stroke(
                    contourPath(contours.provinceLines),
                    with: .color(ink.opacity(0.43)),
                    style: StrokeStyle(lineWidth: 0.7, dash: [2.5, 2.5])
                )
            }

            let projectedLegs = legs.map { leg in
                leg.map { project($0.latitude, $0.longitude) }
            }
            let route = linePath(projectedLegs)
            context.stroke(linePath(referenceLegs.map { $0.map { project($0.latitude, $0.longitude) } }),
                           with: .color(ink.opacity(0.34)), lineWidth: 1.6)
            context.stroke(
                route,
                with: .color(paper.opacity(0.92)),
                style: StrokeStyle(lineWidth: 5.2, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                route,
                with: .color(ink),
                style: StrokeStyle(lineWidth: 2.9, lineCap: .round, lineJoin: .round)
            )

            let firstPoint = project(first.latitude, first.longitude)
            let lastPoint = project(last.latitude, last.longitude)
            drawDot(context: context, at: firstPoint, radius: 3.2, fill: paper, stroke: ink)
            drawDot(context: context, at: lastPoint, radius: 3.2, fill: ink, stroke: paper)

            var occupied = [CGRect]()
            var labels = Set<String>()
            let fontSize = min(11.0, max(7.0, size.width / 22))

            func drawLabel(_ name: String, at point: CGPoint, font: CGFloat) {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, labels.insert(clean).inserted else { return }
                let text = Text(verbatim: clean)
                    .font(.system(size: font, weight: .semibold))
                let resolved = context.resolve(text.foregroundStyle(ink))
                let measured = resolved.measure(in: size)
                let origin = CGPoint(
                    x: max(2, min(size.width - measured.width - 2, point.x + 6)),
                    y: max(1, min(size.height - measured.height - 1, point.y - measured.height / 2))
                )
                let rect = CGRect(origin: origin, size: measured)
                if occupied.contains(where: { $0.intersects(rect.insetBy(dx: -2, dy: -1)) }) {
                    labels.remove(clean)
                    return
                }
                occupied.append(rect)
                let halo = context.resolve(text.foregroundStyle(paper))
                for offset in [
                    CGPoint(x: 0, y: 1), CGPoint(x: 0, y: -1),
                    CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0)
                ] {
                    context.draw(
                        halo,
                        at: CGPoint(x: origin.x + offset.x, y: origin.y + offset.y),
                        anchor: .topLeading
                    )
                }
                context.draw(resolved, at: origin, anchor: .topLeading)
            }

            drawLabel(from, at: firstPoint, font: min(12, fontSize + 1))
            drawLabel(to, at: lastPoint, font: min(12, fontSize + 1))

            func distanceToRoute(_ point: CGPoint) -> CGFloat {
                projectedLegs.reduce(CGFloat.greatestFiniteMagnitude) { current, line in
                    guard line.count >= 2 else { return current }
                    let nearest = zip(line, line.dropFirst()).reduce(CGFloat.greatestFiniteMagnitude) {
                        best, pair in
                        let a = pair.0
                        let b = pair.1
                        let dx = b.x - a.x
                        let dy = b.y - a.y
                        let denominator = max(0.000001, dx * dx + dy * dy)
                        let fraction = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / denominator))
                        let x = a.x + fraction * dx
                        let y = a.y + fraction * dy
                        return min(best, hypot(point.x - x, point.y - y))
                    }
                    return min(current, nearest)
                }
            }

            if layers.contains(.majorCities), let geography {
                let limit = max(3, min(10, Int(size.width / 25)))
                let cityCandidates = geography.cities
                    .map { city in
                        (city, distanceToRoute(project(city.lat, city.lon)))
                    }
                    .filter { $0.1 <= max(12, size.width * 0.085) }
                    .sorted { $0.1 < $1.1 }
                for item in cityCandidates.prefix(limit) {
                    let name = item.0.name.hasSuffix("市")
                        ? String(item.0.name.dropLast())
                        : item.0.name
                    let point = project(item.0.lat, item.0.lon)
                    drawDot(context: context, at: point, radius: 1.6, fill: paper, stroke: ink)
                    drawLabel(name, at: point, font: max(7, fontSize - 1))
                }
            }

            if layers.contains(.allStations), stations.count == legs.count + 1 {
                let stationPoints = legs.map { leg in
                    leg.first.map { project($0.latitude, $0.longitude) }
                } + [legs.last?.last.map { project($0.latitude, $0.longitude) }]
                for (index, point) in stationPoints.enumerated() {
                    guard let point, stations.indices.contains(index) else { continue }
                    drawDot(context: context, at: point, radius: 1.8, fill: paper, stroke: ink)
                    drawLabel(stations[index], at: point, font: max(6.5, fontSize - 1.5))
                }
            }
        }
        .clipped()
        .accessibilityLabel("实际乘车区间地图，\(from)至\(to)")
    }

    private func drawDot(
        context: GraphicsContext,
        at point: CGPoint,
        radius: CGFloat,
        fill: Color,
        stroke: Color
    ) {
        let rect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        let dot = Path(ellipseIn: rect)
        context.fill(dot, with: .color(fill))
        context.stroke(dot, with: .color(stroke), lineWidth: 1)
    }
}
