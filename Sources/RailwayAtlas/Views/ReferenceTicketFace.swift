import RailwayCore
import SwiftUI

extension RailwayPostcardTicket {
    var paperSeatSpans: [PaperSpan] {
        var spans: [PaperSpan] = []
        if !printedCoach.isEmpty {
            var number = printedCoach[...]
            if number.first == "加" {
                spans.append(.seatText("加"))
                number = number.dropFirst()
            }
            if !number.isEmpty { spans.append(PaperSpan(String(number), field:"coach")) }
            spans.append(.unit("车"))
        }
        let gap: CGFloat = spans.isEmpty ? 0 : 0.31
        switch paperSeat {
        case let .numbered(number, suffix):
            spans.append(PaperSpan(number, field:"seat", gap:gap))
            if suffix.isEmpty {
                spans.append(.unit("号"))
            } else {
                spans.append(.seatText("号"))
                spans.append(suffix.first?.isASCII == true ? PaperSpan(suffix, field:"seat") : .seatText(suffix))
            }
        case let .literal(value):
            if !value.isEmpty {
                spans.append(value.allSatisfy { !$0.isASCII } ? .seatText(value, gap:gap) : PaperSpan(value, gap:gap))
            }
        }
        return spans
    }

    func compactQRText(for journey: RailJourney) -> String {
        ["铁路纪念票", "\(date.isEmpty ? journey.date : date) \(journey.train)",
         "\(journey.from) → \(journey.to)", ticketNumber, "https://wongary.github.io/railway-atlas"]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
    func qrText(for journey: RailJourney, receipt: Bool) -> String {
        let fields = [
            ("车次", journey.train), ("出发站", journey.from), ("到达站", journey.to),
            ("乘车日期", date.isEmpty ? journey.date : date), ("发车时间", departureTime.isEmpty ? journey.departure : departureTime),
            ("席别", seatClass), ("车厢", printedCoach), ("席位", seatLabel), ("票价", printedFare),
            ("标记", ticketMark), ("检票", checkNumber), ("组号", groupNumber), ("上票号", ticketNumber), ("下票号", serialNumber),
            ("乘车人", shownPassenger), ("证件", maskedID), ("证件类型", documentLabel),
            ("发售处", printedIssuer), ("出发站拼音", originLatin), ("到达站拼音", destinationLatin),
            ("票种",kind.rawValue), ("票面用语", usageText), ("补充用语", fifth.isEmpty ? "" : sixth),
            ("事由", purpose), ("签证", visa), ("加快等级", acceleration), ("经由", via), ("终到站", finalStation), ("有效期", validity),
            ("说明", notice), ("补充", secondNotice)
        ]
        let rows = fields.compactMap { key, raw -> String? in
            let value = raw.split(whereSeparator: \.isNewline).joined(separator:" ").trimmingCharacters(in:.whitespaces)
            return value.isEmpty ? nil : "\(key)：\(value)"
        }
        return (["铁路图鉴 · 收藏样张"] + rows + ["https://wongary.github.io/railway-atlas"]).joined(separator:"\n")
    }

    /// 2024 年电子发票（铁路电子客票）复刻样张的二维码文字。
    /// 只放查验所需的少量字段，保证 110 点见方的二维码仍能读回；
    /// 不含完整证件号，也不冒充真实发票查验数据。
    func invoiceQRText(for journey: RailJourney) -> String {
        let date = invoiceDate.isEmpty ? (self.date.isEmpty ? journey.date : self.date) : invoiceDate
        let time = departureTime.isEmpty ? journey.departure : departureTime
        let rows = [
            "铁路图鉴 · 电子发票纪念样张",
            "发票号码：\(printedInvoiceNumber)",
            "开票日期：\(printedInvoiceDate)",
            "电子客票号：\(printedElectronicTicketNumber)",
            "购买方名称：\(buyerName)",
            "车次：\(journey.train) \(journey.from)→\(journey.to)",
            "乘车：\(date) \(time)开",
            "席别：\(seatClass) \(printedPlace)",
            "票价：\(printedFare)",
            "乘车人：\(shownPassenger)",
            "身份证件号：\(maskedID)",
            "说明：纪念样张，不能用于报销",
            "https://wongary.github.io/railway-atlas"
        ]
        return rows.filter { !$0.hasSuffix("：") }.joined(separator:"\n")
    }
}

struct ReferenceTicketFace: View {
    let blue: Bool
    let receipt: Bool
    let ticket: RailwayPostcardTicket
    let journey: RailJourney
    let shareCode: CGImage?
    @AppStorage(PaperType.key) private var savedType = Data()
    var typeOverride: PaperType?
    private var type: PaperType { typeOverride ?? .read(savedType) }

    private var tint: Color { blue ? Color(red:0.26,green:0.54,blue:0.58) : Color(red:0.64,green:0.35,blue:0.34) }
    private var ink: Color { Color(red:0.13,green:0.15,blue:0.13) }
    private func label(_ value: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat,
                       _ alignment: Alignment = .leading, _ colour: Color? = nil, role: String = "body") -> some View {
        label([PaperSpan(value,role:role)],x,y,width,size,alignment,colour)
    }
    private func label(_ spans: [PaperSpan], _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat,
                       _ alignment: Alignment = .leading, _ colour: Color? = nil) -> some View {
        PaperInkText(spans:spans,size:size,alignment:alignment,colour:colour ?? ink,type:type)
            .frame(width:width,height:size*1.4)
            .position(x:x+width/2,y:y-size*0.3)
    }
    private func station(_ name: String, _ latin: String, _ x: CGFloat) -> some View {
        let clean = name.hasSuffix("站") ? String(name.dropLast()) : name
        let spaced = clean.count == 2 ? clean.map(String.init).joined(separator:"　") : clean
        return ZStack(alignment:.topLeading) {
            label([PaperSpan(spaced,role:"station"), PaperSpan("站",factor:0.53,rise:0.12,gap:0.08)],
                  x-99,95,198,38,.center)
            label(latin,x-94,121,188,25,.center,role:"times")
        }
    }
    private var calendar: [PaperSpan] {
        let raw = ticket.date.isEmpty ? journey.date : ticket.date
        let components = raw.split(separator:"-")
        var spans = [PaperSpan(raw)]
        if components.count == 3 {
            spans = [PaperSpan(String(components[0]),field:"year"),.unit("年"),
                     PaperSpan(String(components[1]),field:"month",gap:0.12),.unit("月"),
                     PaperSpan(String(components[2]),field:"day",gap:0.12),.unit("日")]
        }
        let time = ticket.departureTime.isEmpty ? journey.departure : ticket.departureTime
        return time.isEmpty ? spans : spans + [PaperSpan(time,field:"time",gap:0.35),.unit("开")]
    }
    private var fare: [PaperSpan] {
        let integer = ticket.printedFare.prefix { $0 != "." }
        return [PaperSpan("¥",factor:0.83,rise:0.065,field:"fareSign"), PaperSpan(String(integer),field:"fare",gap:0.15),
                PaperSpan(String(ticket.printedFare.dropFirst(integer.count)),field:"fraction"), .unit("元")]
    }
    private var back: some View {
        let guidance = ticket.kind.travel ? "请按票面记载的日期、车次和区间乘车。\n实名制车票请随身携带购票时使用的有效身份证件。" :
            "报销凭证请妥善保管，遗失不补。\n退票、改签时请按铁路规定办理。"
        return ZStack(alignment:.topLeading) {
            label(ticket.kind.travel ? "乘车须知" : "报销凭证使用须知",30,72,580,31,.center)
            Text(verbatim:ticket.backText.isEmpty ? guidance : ticket.backText)
                .font(type.font(17)).foregroundStyle(ink).frame(width:550,height:210,alignment:.topLeading)
                .minimumScaleFactor(0.45).position(x:320,y:206)
            if !blue && ticket.stripe { Color(red:0.29,green:0.24,blue:0.22).frame(width:640,height:21).position(x:320,y:342.5) }
            label("铁路图鉴 · 旅程收藏",40,383,560,14,.center)
        }
    }
    private var cutEdges: some View {
        Canvas { ctx,_ in
            var notches=Path()
            for i in stride(from:9.0,to:blue ? 404.0 : 640.0,by:12) {
                for side in [0.0,blue ? 640.0 : 404.0] {
                    notches.addEllipse(in:.init(x:(blue ? side : i)-1.7,y:(blue ? i : side)-1.7,width:3.4,height:3.4))
                }
            }
            ctx.fill(notches,with:.color(.white.opacity(0.85)))
        }.accessibilityHidden(true)
    }
    var body: some View {
        let rgb = blue ? (0.82,0.91,0.92) : (0.97,0.85,0.81)
        ZStack(alignment:.topLeading) {
            LinearGradient(colors:[Color(red:rgb.0,green:rgb.1,blue:rgb.2),Color(red:0.95,green:0.94,blue:0.89),Color(red:rgb.0,green:rgb.1,blue:rgb.2)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
            if ticket.back { back } else {
            if !blue {
                Canvas { ctx, size in
                    var grain = Path()
                    for x in stride(from: -size.height, through: size.width, by: 3.5) {
                        grain.move(to: CGPoint(x: x, y: 0))
                        grain.addLine(to: CGPoint(x: x + size.height, y: size.height))
                    }
                    ctx.stroke(grain, with: .color(tint.opacity(0.15)), lineWidth: 0.5)
                    let mark = Text("中国铁路 · 纪念").font(.system(size: 12, weight: .medium)).foregroundStyle(tint.opacity(0.17))
                    for row in 0..<7 {
                        for col in 0..<6 {
                            ctx.draw(mark, at: CGPoint(x: col * 130 + (row % 2) * 55, y: row * 65 + 14))
                        }
                    }
                }.accessibilityHidden(true)
            }
            if receipt {
                Canvas { context, _ in
                    var train = Path()
                    train.move(to:.init(x:166,y:235))
                    train.addQuadCurve(to:.init(x:266,y:201),control:.init(x:197,y:202))
                    train.addLine(to:.init(x:640,y:194)); train.addLine(to:.init(x:640,y:225))
                    train.addLine(to:.init(x:179,y:241))
                    train.addQuadCurve(to:.init(x:166,y:235),control:.init(x:158,y:242))
                    context.fill(train,with:.color(tint.opacity(0.13)))
                    var windows = Path()
                    for x in stride(from:276.0,to:640.0,by:19.0) {
                        windows.addRect(.init(x:x,y:205-(x-276)/65,width:12,height:6))
                    }
                    windows.move(to:.init(x:192,y:223))
                    windows.addQuadCurve(to:.init(x:253,y:205),control:.init(x:211,y:207))
                    windows.addLine(to:.init(x:247,y:214)); windows.closeSubpath()
                    context.fill(windows,with:.color(tint.opacity(0.20)))
                }.accessibilityHidden(true)
            }
            let stockNumber: [PaperSpan] = ticket.groupNumber.isEmpty
                ? [PaperSpan(ticket.ticketNumber,role:"station")]
                : [PaperSpan(ticket.groupNumber,role:"station",factor:0.82,gap:0.18), PaperSpan(ticket.ticketNumber,role:"station")]
            label(stockNumber,25,38,ticket.groupNumber.isEmpty ? 230 : 260,ticket.groupNumber.isEmpty ? 27 : 24,.leading,
                  Color(red:0.86,green:0.06,blue:0.10))
            if !ticket.checkNumber.isEmpty {
                label(ticket.checkNumber.hasPrefix("检票") ? ticket.checkNumber : "检票：\(ticket.checkNumber)",347,37,268,26,.trailing)
            }
            station(journey.from,ticket.originLatin,140)
            station(journey.to,ticket.destinationLatin,494)
            label([PaperSpan(journey.train,role:"train",field:"trainCode")],252,90,136,36,.center)
            Path { p in p.move(to:.init(x:260,y:98));p.addLine(to:.init(x:380,y:98));p.addLine(to:.init(x:372,y:93)) }.stroke(ink,lineWidth:1.6)
            label(calendar,26,156,350,31)
            label(ticket.paperSeatSpans,378,156,209,31,.center)
            if !ticket.fare.isEmpty { label(fare,26,192,190,32) }
            Group {
                let diameter: CGFloat = min(24,(ticket.customMark.isEmpty ? 145.0 : 105.0)/CGFloat(max(1,ticket.orderedMarks.count))-2)
                HStack(spacing:2) {
                    ForEach(ticket.orderedMarks, id:\.self) { mark in
                        Text(mark).font(type.font(diameter-5))
                            .frame(width:diameter,height:diameter).overlay(Circle().stroke(ink,lineWidth:1))
                    }
                    if !ticket.customMark.isEmpty {
                        Text(verbatim: ticket.customMark).font(type.font(16))
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                }.foregroundStyle(ink).frame(width:158).position(x:310,y:182)
            }
            label([.seatText(ticket.seatClass)],378,192,209,31,.center)
            label(ticket.throughLine1,27,230,435,25)
            label(ticket.throughLine2,27,259,435,25)
            if !ticket.purpose.isEmpty { label("事由：" + ticket.purpose,27,278,230,13) }
            if !ticket.visa.isEmpty { label("签证：" + ticket.visa,266,278,203,13) }
            label([PaperSpan(ticket.maskedID,field:"identity"),PaperSpan(ticket.shownPassenger,factor:25.0/31,gap:ticket.maskedID.isEmpty ? 0 : 15.0/31)],27,301,442,31)
            if ticket.framed { Rectangle().stroke(tint,style:.init(lineWidth:1,dash:[4,3])).frame(width:420,height:52).position(x:242,y:333) }
            label(ticket.notice,41.5,328,401,21,.center)
            label(ticket.secondNotice,38,351,408,21,.center)
            let compact = shareCode == nil && !ticket.fullTicketQR
            if let code = shareCode ?? PostcardRouteShare.ticketCode(compact ? ticket.compactQRText(for: journey) : ticket.qrText(for: journey, receipt: receipt)) {
                Image(decorative:code,scale:1).interpolation(.none).resizable()
                    .frame(width:compact ? 80 : 134,height:compact ? 80 : 134).position(x:547.5,y:295)
            } else {
                label("文字过长，无法编码",478,304,137,13,.center)
            }
            if blue {
                Canvas { ctx, _ in
                    let cr = Text("CR").font(.system(size: 5.5)).foregroundStyle(tint)
                    for x in stride(from: 0.0, to: 640.0, by: 7.6) {
                        ctx.draw(cr, at: CGPoint(x: x, y: 366), anchor: .leading)
                    }
                }.accessibilityHidden(true)
                tint.opacity(0.60).frame(width:640,height:34).position(x:320,y:387)
            }
            let doc = ticket.printedDocument(blue: blue)
            let bottomInk = type.bottomInk ?? .tall
            label([PaperSpan(ticket.serialNumber,role:"serial",factor:bottomInk.serialSize,field:"serialNumber"),
                   PaperSpan(doc,role:"serial",factor:0.90,field:"docSuffix",gap:0.90)],
                  27,395,ticket.printedIssuer.isEmpty ? 576 : 320,26)
            label(ticket.printedIssuer,350,394,266,19)
            }
            cutEdges
        }
        .frame(width:640,height:404)
        .scaleEffect(440/404.0)
        .frame(width:440*85.6/54,height:440)
        .clipped()
    }
}
