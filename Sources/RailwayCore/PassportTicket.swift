import Foundation

/// Ownership and travel confirmation are independent. Raw passenger names are never stored.
public enum PassportPassenger: String, Codable, CaseIterable, Sendable {
    case mine = "本人", other = "非本人", unknown = "待核对"

    static func column(_ value: String) -> Self { Self(rawValue: value) ?? .unknown }
}

/// Personal passport conventions. Never uppercase seat suffixes or guess a berth from a hard-seat number.
public struct PassportSeat: Equatable, Sendable {
    public var code: String
    public var label: String
    public var kind: String
    public static func read(_ input: String, seatClass: String = "") -> Self {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = raw.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
        if s.hasPrefix("'") { s.removeFirst() } // Excel text prefix, not a formula.
        let levels = ["下":"1","中":"2","上":"3"]
        func berth(_ n: Int, _ word: String) -> Self {
            .init(code:String(format:"%03d",n) + levels[word]!, label:"\(n)号\(word)铺", kind:"卧铺")
        }
        if let m = s.wholeMatch(of: #/([0-9]{1,3})号?([上中下])铺?/#), let n = Int(m.1), n > 0 {
            return berth(n,String(m.2))
        }
        if let m = s.wholeMatch(of: #/([上中下])铺([0-9]{1,3})号?/#), let n = Int(m.2), n > 0 {
            return berth(n,String(m.1))
        }
        if let m = s.wholeMatch(of: #/([上中下])铺?/#) {
            return .init(code:"",label:"\(m.1)铺",kind:"仅知铺别")
        }
        // On paper the convertible berth letter follows 号, even when it is uppercase.
        if let m = s.wholeMatch(of: #/([0-9]{1,3})号([A-Za-z])/#), let n = Int(m.1), n > 0 {
            let letter = m.2.lowercased()
            return .init(code: String(format:"%03d", n) + letter, label:"\(n)\(letter)", kind:"卧代座")
        }
        if let m = s.wholeMatch(of: #/([0-9]{1,3})([a-zA-Z])号?/#), let n = Int(m.1), n > 0 {
            let suffix = String(m.2)
            return .init(code:String(format:"%03d",n) + suffix, label:"\(n)\(suffix)",
                         kind:suffix == suffix.lowercased() ? "卧代座" : "座位")
        }
        if ["无座","不对号入座"].contains(s) { return .init(code:"",label:s,kind:s) }
        let sleeper = (seatClass.contains("卧") || seatClass.contains("双软")) && !seatClass.contains("代")
        if let m = s.wholeMatch(of: #/([0-9]{1,4})(号?)/#), let value = Int(m.1), value > 0 {
            if sleeper && m.2.isEmpty && value >= 11 {
                if let word = ["1":"下","2":"中","3":"上"][String(m.1.suffix(1))] {
                    return berth(value / 10,word)
                }
            }
            if !sleeper && !seatClass.isEmpty && !seatClass.contains("卧") && m.1.count <= 3 {
                return .init(code:"",label:"\(value)号",kind:"数字座号")
            }
        }
        return .init(code:"",label:raw,kind:raw.isEmpty ? "" : "待核对")
    }
}

/// A paper spelling, independent of the raw field stored in the passport or postcard editor.
public enum PaperSeat: Equatable, Sendable {
    case numbered(String, afterNumberSign: String)
    case literal(String)

    public init(_ input: String, seatClass: String) {
        let parsed = PassportSeat.read(input, seatClass: seatClass)
        let prefix = String(parsed.code.dropLast())
        switch parsed.kind {
        case "卧代座":
            self = .numbered(prefix, afterNumberSign: parsed.code.suffix(1).uppercased())
        case "座位":
            let row = Int(prefix) ?? 0
            self = .numbered(String(format: "%02d", row) + parsed.code.suffix(1), afterNumberSign: "")
        case "卧铺":
            self = .numbered(prefix, afterNumberSign: String(parsed.label.suffix(2)))
        default:
            let raw = parsed.label.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
            if let m = raw.wholeMatch(of: #/'?([0-9]{1,3})号?/#), let n = Int(m.1), n > 0 {
                self = .numbered(String(format: "%03d", n), afterNumberSign: "")
            } else {
                self = .literal(parsed.label)
            }
        }
    }

    public var label: String {
        switch self {
        case let .numbered(number, suffix): number + "号" + suffix
        case let .literal(value): value
        }
    }

    public static func coach(_ input: String) -> String {
        var raw = input.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
        if raw.hasSuffix("车厢") { raw.removeLast(2) } else if raw.hasSuffix("车") { raw.removeLast() }
        if let m = raw.wholeMatch(of: #/([0-9]{1,2})/#), let n = Int(m.1) { return String(format: "%02d", n) }
        return raw
    }
}

public struct PassportTicket: Codable, Hashable, Sendable {
    public var seatClass = "", coach = "", seat = "", attribute = "", fare = "", basis = ""
    /// The imported basis is retained as evidence, including on legacy redemption tickets.
    public var fareSource: String?
    public static let manualFareSource = "手填"
    public var passengerOwner: PassportPassenger?
    public var pointsProject: String?
    /// Numbers printed on a paper ticket and read by OCR: the red upper number (letter + six
    /// digits) and the 21-character lower serial. Kept so a postcard reuses them verbatim.
    public var printedNumber: String?
    public var printedSerial: String?
    public var printedMarks: String?
    public var paperKind: String?
    public var paperUsage: String?
    public init() {}
    /// 21-character lower serial: 5-digit station code, 5-digit sale method and window,
    /// 4-digit settlement month-day, 7-character ticket number.
    public static func readSerial(_ text: String) -> String? {
        let compact = text.uppercased().filter { !$0.isWhitespace }
        return compact.wholeMatch(of: #/[0-9]{14}[A-Z0-9]{7}/#).map { String($0.output) }
    }
    public static func readNumber(_ text: String) -> String? {
        let compact = text.uppercased().filter { !$0.isWhitespace }
        return compact.wholeMatch(of: #/(?:[A-Z][0-9]{2})?[A-Z][0-9]{6}/#).map { String($0.output) }
    }
    public static func fromColumns(points: Bool = false, _ get: ([String]) -> String) -> Self? {
        var t = Self()
        t.seatClass = get(["席别","seatclass"]); t.coach = get(["车厢号","车厢","coach"])
        t.seat = get(["座位号","铺位","seat"])
        if t.seat.isEmpty { t.seat = get(["席位编码","seatcode"]) }
        t.attribute = get(["车票属性","票种","tickettype"])
        t.printedNumber = Self.readNumber(get(["上票号","printednumber"]))
        t.printedSerial = Self.readSerial(get(["下票号","printedserial"]))
        let kind = get(["纸票种类","paperkind"]), marks = get(["票面标记","printedmarks"]), usage = get(["票面用语","paperusage"])
        if !kind.isEmpty { t.paperKind = kind }
        if !marks.isEmpty || !kind.isEmpty { t.printedMarks = marks }
        if !usage.isEmpty { t.paperUsage = usage }
        t.fare = get(["票价（元）","票价(元)","票价","fare"]); t.basis = get(["计价依据","farebasis"])
        if get(["票价录入方式","faresource"]) == Self.manualFareSource { t.fareSource = Self.manualFareSource }
        let project = get(["积分项目","pointsproject"])
        if !project.isEmpty { t.pointsProject = project }
        let owner = get(["乘车人归属","归属标记","passengerowner"])
        if !owner.isEmpty || points || !project.isEmpty || !get(PassportPointsPassenger.fields).isEmpty {
            t.passengerOwner = .column(owner)
        }
        return t.isEmpty ? nil : t
    }
    public var isEmpty: Bool { [seatClass,coach,seat,attribute,fare,basis,printedMarks ?? "",paperKind ?? "",paperUsage ?? ""].allSatisfy(\.isEmpty) && fareSource == nil && passengerOwner == nil && pointsProject == nil && printedNumber == nil && printedSerial == nil }
    public var valid: Bool { [seatClass,coach,seat,attribute,fare,pointsProject ?? "",paperKind ?? "",printedMarks ?? "",paperUsage ?? "",printedNumber ?? "",printedSerial ?? ""].allSatisfy { $0.count <= 100 } && basis.count <= 250 }
    public var isRedemption: Bool {
        ["兑换车票","车票兑换","积分兑换车票"].contains(pointsProject ?? "") || basis.hasPrefix("兑换支出绝对值 ÷ 100")
    }
    public var place: PassportSeat { .read(seat, seatClass:seatClass) }
    public var fareBasisLabel: String {
        guard fareSource == Self.manualFareSource else { return basis }
        let entry = fare.isEmpty ? "手动留空" : "手填票价"
        return basis.isEmpty ? entry : "\(entry)；原计价依据：\(basis)"
    }
    public var description: String {
        [seatClass, coach.isEmpty ? "" : "\(coach)车", place.label,
         place.kind == "卧代座" && !seatClass.contains("代") ? "卧代座" : "",
         place.code.isEmpty ? "" : "编码 \(place.code)", attribute,
         fare.isEmpty ? "" : "\(fare) 元"].filter { !$0.isEmpty }.joined(separator:" · ")
    }
    /// Only blank fields are filled. Conflicting seats keep their original provenance.
    public mutating func fillBlanks(from other: Self) -> Bool {
        let before = self
        if !seat.isEmpty && !other.seat.isEmpty {
            let lhs = PassportSeat.read(seat,seatClass:seatClass.isEmpty ? other.seatClass : seatClass)
            let rhs = PassportSeat.read(other.seat,seatClass:other.seatClass)
            guard lhs.label == rhs.label && lhs.kind == rhs.kind else { return false }
        }
        if !coach.isEmpty && !other.coach.isEmpty && coach != other.coach &&
            (Int(coach) == nil || Int(coach) != Int(other.coach)) { return false }
        if !seatClass.isEmpty && !other.seatClass.isEmpty && seatClass != other.seatClass { return false }
        if seatClass.isEmpty { seatClass = other.seatClass }; if coach.isEmpty { coach = other.coach }
        if seat.isEmpty { seat = other.seat }
        if attribute.isEmpty || attribute == "待定" { if !other.attribute.isEmpty { attribute = other.attribute } }
        if printedNumber == nil { printedNumber = other.printedNumber }
        if printedSerial == nil { printedSerial = other.printedSerial }
        if printedMarks == nil { printedMarks = other.printedMarks }
        if paperKind == nil { paperKind = other.paperKind }
        if paperUsage == nil { paperUsage = other.paperUsage }
        if fareSource != Self.manualFareSource {
            if fare.isEmpty && !other.fare.isEmpty { fare = other.fare; basis = other.basis; fareSource = other.fareSource }
            if basis.isEmpty && fare == other.fare && other.fareSource != Self.manualFareSource { basis = other.basis }
        }
        return before != self
    }
}

public enum PassportFare {
    public static let inputHint = "请输入非负金额，最多两位小数，如 98.5；不知道票价可留空。"

    /// Empty is unknown, "0" is a recorded price. Normalize digits without rounding.
    public static func normalized(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .widthInsensitive, locale: nil)
        if text.isEmpty { return "" }
        guard text.utf8.count <= 100,
              let m = text.wholeMatch(of: #/([0-9]+)(?:\.([0-9]{1,2}))?/#) else { return nil }
        let digits = m.1.drop(while: { $0 == "0" })
        let whole = digits.isEmpty ? "0" : String(digits)
        var fraction = String(m.2 ?? "")
        while fraction.last == "0" { fraction.removeLast() }
        return fraction.isEmpty ? whole : "\(whole).\(fraction)"
    }
}

extension RailJourney {
    /// Validate an explicit edit. Re-saving an untouched legacy value does not rewrite its source.
    public func applyingFare(_ input: String) -> Self? {
        let old = ticket?.fare ?? ""
        if old == input { return self }
        guard let amount = PassportFare.normalized(input) else { return nil }
        if PassportFare.normalized(old) == amount { return self }
        var result = self
        var t = ticket ?? PassportTicket()
        t.fare = amount; t.fareSource = PassportTicket.manualFareSource
        result.ticket = t
        return result
    }
    public var ledgerDuplicateKey: String {
        if allowsPersonalFootprint { return duplicateKey }
        return [duplicateKey, passengerOwner?.rawValue ?? "", ticket?.coach ?? "", ticket?.seat ?? ""].joined(separator:"\u{1f}")
    }
    public var isPointsRedemption: Bool {
        ticket?.isRedemption == true || ["兑换车票","车票兑换","积分兑换车票"].contains(String(note.prefix(while: { $0 != "；" })))
    }
    /// Existing manually confirmed rides have no ownership column. Preserve their status.
    /// A legacy redemption supplies a reason to ask, not an answer about the person.
    public var passengerOwner: PassportPassenger? { ticket?.passengerOwner ?? (isPointsRedemption ? .unknown : nil) }
    public var allowsPersonalFootprint: Bool { passengerOwner == nil || passengerOwner == .mine }
    public var isPersonalTravel: Bool { status == .travelled && allowsPersonalFootprint }
    public mutating func setPassenger(_ value: PassportPassenger) {
        var t = ticket ?? PassportTicket(); t.passengerOwner = value; ticket = t
    }
}
