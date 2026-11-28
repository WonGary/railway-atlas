import Foundation
import RailwayCore
import SwiftUI
import Vision

@MainActor
enum PostcardDeliveryValidation {
    static let simulatorFlag = "--paper-ticket-check"

    static func runWithReceipt(in directory: URL) async {
        var report = ["status":"PASS", "bundle":Bundle.main.bundleURL.path]
        do {
            try await run(in:directory)
        } catch {
            report["status"] = "FAIL"
            report["error"] = error.localizedDescription
        }
        if let json = try? JSONEncoder().encode(report) {
            try? json.write(to:directory.appendingPathComponent("paper-ticket.json"),options:.atomic)
        }
    }

    static func run(in directory: URL) async throws {
        let journey = RailJourney(date:"2026-11-26",train:"D174",from:"陇南",to:"广元",departure:"13:22",
                                  status:.travelled,note:"仅作本机验收")
        let share = try await PostcardRouteShare.url(journey)
        guard let image = PostcardRouteShare.qr(share) else { throw DataError.invalid("区间分享码生成失败") }
        guard share.absoluteString.contains("trip=880000D17403"), !share.absoluteString.contains("note")
        else { throw DataError.invalid("D174 公开分享字段有误：\(share.absoluteString)") }
        #if targetEnvironment(simulator)
        // The host scans the actual files delivered by this installed simulator app.
        try PostcardOutput.png.encode(image).write(to:directory.appendingPathComponent("share-code.png"))
        #else
        try checkScan(image, expected:share, label:"区间分享码")
        #endif
        let core = NationalJourneyPaths.shared
        guard let full = try await core.timetable(train:journey.train,date:journey.date),
              let route = try await core.journey(full,from:journey.from,to:journey.to),
              route.legs.count == 1 else { throw DataError.invalid("日期和区间不匹配") }
        let w = 1395, h = 880
        var ticket = RailwayPostcardTicket.randomSample(for:journey)
        ticket.ticketNumber = "R012345"
        guard ticket.serialNumber.hasSuffix("R012345") else { throw DataError.invalid("随机票号未联动") }
        ticket.linkNumbers(false); ticket.manualSerial = "ATLAS-971Q001002"; ticket.ticketNumber = "A000007"
        guard ticket.serialNumber == "ATLAS-971Q001002" else { throw DataError.invalid("手填下票号被覆盖") }
        ticket.linkNumbers(true)
        guard ticket.serialNumber == "ATLAS-971A000007" else { throw DataError.invalid("下票号前缀或末七位错误") }
        ticket.selectClass("硬卧"); ticket.seatNumber = "03下铺"; ticket.coachNumber = "07"
        ticket.passengerName = "样张旅客"; ticket.identityNumber = "RA99123456780027"
        ticket.checkNumber = "7、8"; ticket.marks = ["惠","学"]; ticket.customMark = ""; ticket.fare = "68.50"
        ticket.notice = "陇南至广元"; ticket.secondNotice = "留作旅途纪念"; ticket.issuer = "陇南 · 收藏"
        guard ticket.usageText == "仅供报销使用" else { throw DataError.invalid("蓝票默认用语错误") }
        ticket.usage = .custom
        guard !ticket.qrText(for: journey, receipt:true).contains("票面用语：") else { throw DataError.invalid("自定义用语留空失效") }
        ticket.customUsage = "陇南出发，广元留念"
        ticket.usage = .sameDayTrain
        guard ticket.usageText == "限乘当日当次车", !ticket.qrText(for:journey, receipt:false).contains("票面用语：")
        else { throw DataError.invalid("蓝票用语切换错误") }
        ticket.usage = .custom
        guard TicketText.maskedIdentityNumber(ticket.identityNumber, placeholder:"") == "RA99****0027"
        else { throw DataError.invalid("票面证件号脱敏有误") }
        let text = ticket.qrText(for: journey, receipt:true)
        guard ["席位：03下铺","标记：学惠","下票号：ATLAS-971A000007","证件：RA99****0027","票面用语：陇南出发，广元留念"].allSatisfy(text.contains),
              text.hasSuffix("https://wongary.github.io/railway-atlas"), !text.contains(ticket.identityNumber), !text.contains(journey.note)
        else { throw DataError.invalid("票面文字码有误") }
        try Data(text.utf8).write(to:directory.appendingPathComponent("ticket-text.txt"))
        for style in [PostcardStyle.stockRed, .stockBlue, .stockReceipt] {
            let renderer = ImageRenderer(content:TicketPostcardArt(style:style, journey:journey,
                caption:"",legs:route.legs,stations:route.stations,ticket:ticket,
                shareCode:nil).environment(\.colorScheme,.light))
            renderer.scale = 2
            guard let source = renderer.cgImage, let crop = source.cropping(to:.init(x:(source.width-w)/2,y:0,width:w,height:h))
            else { throw DataError.invalid("参考票面渲染失败") }
            #if !targetEnvironment(simulator)
            if style == .stockReceipt { try checkScan(crop, expected:text, label:"票面文字码") }
            #endif
            for format in PostcardOutput.allCases {
                let data = try format.encode(crop)
                guard !data.isEmpty else { throw DataError.invalid("导出文件为空") }
                let ext = format.type.preferredFilenameExtension ?? format.rawValue
                try data.write(to:directory.appendingPathComponent("\(style.rawValue)-\(format.rawValue).\(ext)"))
            }
        }
        try Data(("PASS\n"+share.absoluteString+"\n").utf8).write(to:directory.appendingPathComponent("postcard-delivery.txt"))
    }

    private static func checkScan(_ image: CGImage, expected: URL, label: String) throws {
        try checkScan(image, expected:expected.absoluteString, label:label)
    }
    private static func checkScan(_ image: CGImage, expected: String, label: String) throws {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage:image).perform([request])
        guard request.results?.contains(where:{ $0.payloadStringValue == expected }) == true
        else { throw DataError.invalid("\(label)未能读回原行程") }
    }
}
