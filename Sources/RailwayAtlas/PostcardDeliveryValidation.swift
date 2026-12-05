import Foundation
import CoreText
import RailwayCore
import SwiftUI
import Vision

@MainActor
enum PostcardDeliveryValidation {
    static let simulatorFlag = "--paper-ticket-check"

    static func specimenProof(in folder: URL) throws {
        _ = PaperCatalog.registerTicketFaces
        var receipts = [String:String]()
        let fontChecks = [
            ("trainCode", "CDGKZ0123456789", "0.601"),
            ("time", "08:38", "0.600"),
            ("seat", "03ACDF", "0.600"),
            ("identity", "2580", "0.600"),
            ("fareSign", "¥￥", "0.600")
        ]
        for (field, sample, version) in fontChecks {
            for c in sample {
                guard let name=PaperCatalog.specimenFace(field,c) else { throw DataError.invalid("缺少 \(field) 字形") }
                let f=CTFontCreateWithName(name as CFString,100,nil)
                var u=Array(String(c).utf16)[0], g=CGGlyph(0)
                guard CTFontCopyPostScriptName(f) as String == name,
                      let loadedVersion = CTFontCopyName(f,kCTFontVersionNameKey) as String?,
                      loadedVersion == "Version \(version)",
                      CTFontGetGlyphsForCharacters(f,&u,&g,1), g != 0
                else { throw DataError.invalid("未载入 \(name) \(version) 的 \(c)") }
                receipts[field]=name
                receipts["\(field)Version"] = loadedVersion
            }
        }
        let tickets: [(train: String, seat: String, blue: Bool)] = [
            ("G4508","017a",true), ("D845","03F",true), ("K104","013b",true),
            ("C2478","08C",true), ("G5286","07A",true),
            ("D239","09D",true), ("D239","09D",false)
        ]
        for (n, sample) in tickets.enumerated() {
            let suffix = sample.seat
            var row=PassportTicket(); row.seat=suffix; row.seatClass="二等座"; row.coach="08"; row.fare="98.5"
            var ride=RailJourney(date:"2026-01-30",train:sample.train,from:"甲东",to:"乙南",departure:n==1 ? "" : "08:38")
            ride.ticket=row
            var ticket=RailwayPostcardTicket.forJourney(ride)
            guard ticket.seatNumber==suffix else { throw DataError.invalid("座号丢失零或大小写") }
            ticket.checkNumber=n==1 ? "" : "5B"; ticket.issuer="纪念样张"
            let renderer=ImageRenderer(content:ReferenceTicketFace(blue:sample.blue,receipt:sample.blue,ticket:ticket,journey:ride,shareCode:nil,typeOverride:PaperType()).environment(\.colorScheme,.light))
            renderer.scale=2
            guard let image=renderer.cgImage else { throw DataError.invalid("纪念票未渲染") }
            let filename = sample.blue ? "native-\(ride.train).png" : "native-\(ride.train)-red.png"
            try PostcardOutput.png.encode(image).write(to:folder.appendingPathComponent(filename))
        }
        try JSONEncoder().encode(receipts).write(to:folder.appendingPathComponent("specimen.json"))
    }

    static func seatProof(in folder: URL) throws {
        let cases: [(String, String, String, String, String?)] = [
            ("硬卧","03","0022","03车002号中铺","middle"),
            ("软卧","06","12上","06车012号上铺",nil),
            ("硬卧","加7","0183","加7车018号上铺","sleeper"),
            ("硬卧代硬座","02","009d","02车009号D","converted"),
            ("软卧代软座","04","019c","04车019号C",nil),
            ("硬座","04","029","04车029号","hard"),
            ("新空调硬座","14","65","14车065号","ac-hard"),
            ("二等座","02","009D","02车09D号","emu"),
            ("一等座","15","06C","15车06C号",nil),
            ("软座","2","9号","02车009号",nil),
            ("新空调软座","4","65","04车065号","ac-soft"),
            ("硬座","08","017a","08车017号A",nil),
            ("软卧","加2","6下铺","加2车006号下铺","lower")
        ]
        let small = PaperSpan.unit("日")
        var results = [String]()
        for (name, coach, raw, expected, filename) in cases {
            var source = PassportTicket()
            source.seatClass = name; source.coach = coach; source.seat = raw
            var ride = RailJourney(date:"2026-01-30",train:"D239",from:"甲东",to:"乙南",departure:"08:38")
            ride.ticket = source
            let ticket = RailwayPostcardTicket.forJourney(ride)
            let spans = ticket.paperSeatSpans
            let nonfinalSign = PaperSpan.seatText("号")
            let expectedSign = expected.hasSuffix("号") ? small : nonfinalSign
            let lastFactor = expected.hasSuffix("铺") ? nonfinalSign.factor : expected.hasSuffix("号") ? small.factor : 1
            let prefix = spans.first
            guard PaperCatalog.seats.contains(where: { $0[1] == name }),
                  ticket.seatNumber == raw, ride.ticket?.seat == raw, ticket.printedPlace == expected,
                  spans.map(\.text).joined() == expected, let sign = spans.first(where: { $0.text == "号" }),
                  sign.factor == expectedSign.factor, sign.rise == expectedSign.rise,
                  spans.last?.factor == lastFactor,
                  !coach.hasPrefix("加") || (prefix?.text == "加" && prefix?.factor == nonfinalSign.factor)
            else { throw DataError.invalid("席位排版不符：\(name) \(raw) → \(ticket.printedPlace)") }
            let text = "甲东站 D239 乙南站\n2026年01月30日08:38开\n\(expected)\n¥98.5元 \(name)"
            guard let scanned = JourneyDocumentImport.paperTicket(text), scanned.ticket?.seatClass == name,
                  RailwayPostcardTicket.forJourney(scanned).printedPlace == expected,
                  scanned.ticket?.place.code == source.place.code
            else { throw DataError.invalid("席位文字回读失败：\(expected)") }
            results.append("\(name) \(raw) → \(expected)")
            if let filename {
                let renderer = ImageRenderer(content:ReferenceTicketFace(blue:true,receipt:false,ticket:ticket,
                    journey:ride,shareCode:nil,typeOverride:PaperType()).environment(\.colorScheme,.light))
                renderer.scale = 2
                guard let image = renderer.cgImage else { throw DataError.invalid("未生成 \(expected) 票样") }
                try PostcardOutput.png.encode(image).write(to:folder.appendingPathComponent("seat-\(filename).png"))
            }
        }
        try results.joined(separator:"\n").write(to:folder.appendingPathComponent("seats.txt"), atomically:true, encoding:.utf8)
    }

    #if os(macOS)
    /// Two launches of the installed app exercise the same save and read paths as the settings
    /// and postcard views. Neither the service name nor the preference domain can be supplied.
    static func checkVaultLaunch(_ args: [String], in directory: URL) throws {
        guard let pos = args.firstIndex(of:"--ticket-vault-proof"), args.indices.contains(pos+2),
              let nonce = UUID(uuidString:args[pos+2]), args.contains("--ui-smoke") else {
            throw DataError.invalid("密码本测试需要隔离目录和 UUID")
        }
        let domain = "app.railwayatlas.qa.ticket." + nonce.uuidString
        guard let prefs = UserDefaults(suiteName:domain) else { throw DataError.invalid("测试偏好域不可用") }
        let store = TicketKeychainStore(service:domain)
        let settings = TicketProfilePreferences(store:store,defaults:prefs)
        let synthetic = try TicketPassengerIdentity(name:"行程测试甲",number:"TEST-VAULT-7302",document:"HZ")
        let action = args[pos+1]
        if action == "save" {
            guard try store.read() == nil, !settings.enabled else { throw DataError.invalid("测试域已使用") }
            try settings.saveAndEnable(synthetic)
            guard prefs.synchronize() else { throw DataError.invalid("保存测试偏好失败") }
        } else if action == "reopen" {
            defer { try? store.remove(); prefs.removePersistentDomain(forName:domain) }
            let ride=RailJourney(date:"2026-11-26",train:"D174",from:"陇南",to:"广元",departure:"13:22")
            var input=RailwayPostcardTicket.forJourney(ride)
            input.selectKind(.receipt); input.document=""; input.passengerName=""; input.identityNumber=""
            input.fullTicketQR = true
            let profile=try settings.readForReceipt(), ticket=input.withDefaultPassenger(profile)
            guard profile == synthetic, ticket.shownPassenger == synthetic.name, ticket.maskedID=="TESTVAULT73**" else {
                throw DataError.invalid("重开后未从测试密码本读取同一份资料")
            }
            let expected=ticket.qrText(for:ride,receipt:true)
            guard expected.contains("乘车人："+synthetic.name), expected.contains("证件："+ticket.maskedID),
                  !expected.contains(synthetic.number), !expected.contains("TESTVAULT7302") else {
                throw DataError.invalid("二维码含未脱敏证件或缺少默认资料")
            }
            let art=ReferenceTicketFace(blue:true,receipt:true,ticket:ticket,journey:ride,shareCode:nil)
            let renderer=ImageRenderer(content:art.environment(\.colorScheme,.light));renderer.scale=2
            guard let image=renderer.cgImage else { throw DataError.invalid("凭证导出失败") }
            try checkScan(image,expected:expected,label:"密码本报销凭证")
            try Data(expected.utf8).write(to:directory.appendingPathComponent("ticket-text.txt"))
            try Data("PASS\nhttps://wongary.github.io/railway-atlas\n".utf8).write(to:directory.appendingPathComponent("postcard-delivery.txt"))
            try PostcardOutput.png.encode(image).write(to:directory.appendingPathComponent("vault.png"))
            try PostcardOutput.ticketPDF.encode(image).write(to:directory.appendingPathComponent("vault.pdf"))
            input.passengerName="手填旅客"
            guard !input.acceptsDefaultPassenger, input.withDefaultPassenger(profile).identityNumber.isEmpty else { throw DataError.invalid("手填与密码本混用") }
            settings.setEnabled(false)
            guard try settings.readForReceipt() == nil, try store.read() == synthetic else { throw DataError.invalid("停用时改动了资料") }
            try settings.remove()
            guard try store.read() == nil, !settings.enabled else { throw DataError.invalid("删除未生效") }
        } else { throw DataError.invalid("未知测试步骤") }
        try Data("PASS\n".utf8).write(to:directory.appendingPathComponent("vault-"+action+".txt"))
    }
    #endif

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
        _ = PaperCatalog.registerTicketFaces
        for name in ["AtlasTicketSong", "AtlasTicketHei"] {
            let font = CTFontCreateWithName(name as CFString, 24, nil)
            guard CTFontCopyPostScriptName(font) as String == name else {
                throw DataError.invalid("票面字体未载入：\(name)")
            }
        }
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
        ticket.setPrintStation("陇南站"); ticket.issueDate = "2026-10-15"
        guard ticket.printStationCode == "45231", let method = Int(ticket.middleCode.prefix(2)), let window = Int(ticket.middleCode.suffix(3)),
              [0...9, 10...19, 30...39].contains(where: { $0.contains(method) }), (1...200).contains(window),
              ticket.serialNumber == "45231" + ticket.middleCode + "1015A000007" else { throw DataError.invalid("售票方式或窗口码超出公开区段") }
        ticket.middleCode = "00010"; ticket.middleCodeEdited = true
        guard ticket.serialNumber == "45231000101015A000007" else { throw DataError.invalid("下票号各段或末七位错误") }
        let rideCode = RailwayPostcardTicket.forJourney(journey).middleCode
        guard rideCode == RailwayPostcardTicket.forJourney(journey).middleCode,
              rideCode == TicketSaleCode.generate(seed: TicketSaleCode.seed(origin: journey.from, destination: journey.to, date: journey.date, train: journey.train)),
              RailwayPostcardTicket.forJourney(journey).printStationCode == "45231" else { throw DataError.invalid("同一行程的出票站或售票码不稳定") }
        guard let scanned = JourneyDocumentImport.paperTicket("Z012345\n北京西站 G337 南昌西站\n2026年12月03日08:05开\n05车12F号\n¥553.0元 二等座\n2115232004 1203Z012345 北京西售"),
              scanned.ticket?.printedNumber == "Z012345", scanned.ticket?.printedSerial == "21152320041203Z012345"
        else { throw DataError.invalid("未从纸票文字读出上下票号") }
        let printed = RailwayPostcardTicket.forJourney(scanned)
        guard printed.ticketNumber == "Z012345", printed.serialNumber == "21152320041203Z012345",
              printed.printStationCode == "21152", printed.printStationName == "北京西", printed.middleCode == "32004",
              printed.middleCodeEdited, !printed.printStationFollowsOrigin else { throw DataError.invalid("原票下票号没有原样沿用") }
        var odd = RailwayPostcardTicket.forJourney(journey)
        odd.applyPrinted(number: "A000001", serial: "21152320041203Z012345")
        guard odd.serialNumber == "21152320041203Z012345", !odd.linksNumbers else { throw DataError.invalid("上下票号末七位不一致时未保留原下票号") }
        var switched = RailwayPostcardTicket.forJourney(journey)
        switched.setPrintStation("上海自售"); switched.middleCode = "00010"; switched.middleCodeEdited = true
        let next = RailJourney(date:"2026-12-03", train:"G337", from:"北京西", to:"南昌西", departure:"08:05")
        let nextSeed = TicketSaleCode.seed(origin: next.from, destination: next.to, date: next.date, train: next.train)
        switched.beginRide(origin: next.from, seed: nextSeed)
        guard switched.printStationName == "北京西", switched.printStationCode == "21152",
              switched.middleCode == TicketSaleCode.generate(seed: nextSeed) else { throw DataError.invalid("换行程后仍沿用上一张票的手填出票站或售票码") }
        ticket.selectClass("硬卧"); ticket.seatNumber = "03下铺"; ticket.coachNumber = "07"
        ticket.passengerName = "样张旅客"; ticket.identityNumber = "RA99123456780027"
        ticket.checkNumber = "7、8"; ticket.marks = ["惠","学"]; ticket.customMark = ""; ticket.fare = "68.50"
        ticket.notice = "陇南至广元"; ticket.secondNotice = "留作旅途纪念"; ticket.issuer = "陇南 · 收藏"
        guard ticket.usageText == "仅供报销使用" else { throw DataError.invalid("蓝票默认用语错误") }
        ticket.usage = .custom
        guard !ticket.qrText(for: journey, receipt:true).contains("票面用语：") else { throw DataError.invalid("自定义用语留空失效") }
        ticket.customUsage = "陇南出发，广元留念"
        ticket.usage = .sameDayTrain
        guard ticket.usageText == "限乘当日当次车", ticket.qrText(for:journey, receipt:false).contains("票面用语：限乘当日当次车")
        else { throw DataError.invalid("蓝票用语切换错误") }
        ticket.usage = .custom
        guard TicketText.maskedIdentityNumber(ticket.identityNumber, placeholder:"") == "RA991234567800**"
        else { throw DataError.invalid("票面证件号脱敏有误") }
        var invoice = ticket
        invoice.invoiceNumber = ""
        invoice.invoiceDate = "2026-11-20"
        invoice.buyerName = "个人"
        invoice.buyerTaxID = ""
        guard invoice.printedInvoiceNumber.count == 20, invoice.printedInvoiceNumber.allSatisfy(\.isNumber),
              invoice.printedInvoiceDate == "2026年11月20日",
              invoice.printedElectronicTicketNumber.count == 21,
              invoice.printedElectronicTicketNumber.hasPrefix("E"),
              let amounts = invoice.invoiceAmounts, amounts.net == "62.84", amounts.tax == "5.66"
        else { throw DataError.invalid("电子发票号码、日期、税额或电子客票号生成有误") }
        invoice.invoiceNumber = "25110100000000000001"
        guard invoice.printedInvoiceNumber == "25110100000000000001" else {
            throw DataError.invalid("手填 20 位发票号码被覆盖")
        }
        invoice.invoiceNumber = "123"
        guard invoice.invoiceValidationMessage != nil else { throw DataError.invalid("短发票号码未提示") }
        invoice.invoiceNumber = ""
        let invoiceText = invoice.invoiceQRText(for: journey)
        guard invoiceText.contains("发票号码：" + invoice.printedInvoiceNumber),
              invoiceText.contains("开票日期：2026年11月20日"),
              invoiceText.contains("电子客票号：E"),
              invoiceText.contains("购买方名称：个人"),
              invoiceText.contains("身份证件号：RA991234567800**"),
              invoiceText.contains("票价：68.50"),
              !invoiceText.contains(invoice.identityNumber),
              invoiceText.hasSuffix("https://wongary.github.io/railway-atlas")
        else { throw DataError.invalid("电子发票文字码字段有误") }
        var through = ticket
        through.selectKind(.through)
        through.acceleration = "普客"; through.via = "沪昆"; through.finalStation = "昆明"; through.validity = "3"
        guard through.throughLine1.contains("普客"), through.throughLine1.contains("经由 沪昆"),
              through.throughLine1.contains("至 昆明站"), through.throughLine2 == "3日内到有效",
              through.qrText(for: journey, receipt: false).contains("经由：沪昆") else {
            throw DataError.invalid("通票加快等级、经由、终到站或有效期未印入")
        }
        var grouped = ticket
        grouped.groupNumber = "A1"; grouped.purpose = "客快"; grouped.visa = "改签"
        let groupedText = grouped.qrText(for: journey, receipt: true)
        guard groupedText.contains("组号：A1"), groupedText.contains("事由：客快"), groupedText.contains("签证：改签") else {
            throw DataError.invalid("组号、事由或签证未写入文字码")
        }
        let text = ticket.qrText(for: journey, receipt:true)
        guard ["席位：003号下铺","标记：学惠","下票号：45231000101015A000007","证件：RA991234567800**","票面用语：陇南出发，广元留念"].allSatisfy(text.contains),
              text.hasSuffix("https://wongary.github.io/railway-atlas"), !text.contains(ticket.identityNumber), !text.contains(journey.note)
        else { throw DataError.invalid("票面文字码有误") }
        let compactText = ticket.compactQRText(for: journey)
        try Data(compactText.utf8).write(to:directory.appendingPathComponent("ticket-text.txt"))
        try verifyPaperCatalog(journey:journey,directory:directory)
        for style in [PostcardStyle.stockRed, .stockBlue, .stockReceipt, .voucherReplica] {
            let sample = style == .voucherReplica ? invoice : ticket
            let renderer = ImageRenderer(content:TicketPostcardArt(style:style, journey:journey,
                caption:"",legs:route.legs,stations:route.stations,ticket:sample,
                shareCode:nil).environment(\.colorScheme,.light))
            renderer.scale = 2
            guard let source = renderer.cgImage, let crop = source.cropping(to:.init(x:(source.width-w)/2,y:0,width:w,height:h))
            else { throw DataError.invalid("参考票面渲染失败") }
            #if !targetEnvironment(simulator)
            let scan: (() throws -> Void)? = style == .stockReceipt
                ? { try checkScan(crop, expected:compactText, label:"简式票面码") }
                : style == .voucherReplica
                    ? { try checkScan(crop, expected:invoiceText, label:"电子发票文字码") }
                    : nil
            #endif
            for format in PostcardOutput.allCases {
                let data = try format.encode(crop)
                guard !data.isEmpty else { throw DataError.invalid("导出文件为空") }
                let ext = format.type.preferredFilenameExtension ?? format.rawValue
                try data.write(to:directory.appendingPathComponent("\(style.rawValue)-\(format.rawValue).\(ext)"))
            }
            #if !targetEnvironment(simulator)
            try scan?()
            #endif
        }
        try Data(("PASS\n"+share.absoluteString+"\n").utf8).write(to:directory.appendingPathComponent("postcard-delivery.txt"))
    }

    private static func verifyPaperCatalog(journey: RailJourney, directory: URL) throws {
        var sample=RailwayPostcardTicket.forJourney(journey)
        try verifyProfilesAndInk(in:directory)
        sample.setPrintStation("北京西")
        guard sample.printStationCode == "21152" else { throw DataError.invalid("异地打印站取码错误") }
        sample.setPrintStation("杭州东")
        guard sample.printStationChoices == ["32001","90041"], sample.printStationChoices.contains(sample.printStationCode),
              sample.printStationHint.contains("2 个站码") else {
            throw DataError.invalid("同名多码站未给出候选或选码超出候选")
        }
        sample.setPrintStation("测试未知站")
        guard sample.printStationCode.isEmpty else { throw DataError.invalid("缺失站码未清空") }
        sample.setPrintStation("")
        guard PaperCatalog.codes.count == 28, Set(PaperCatalog.codes.values).isSubset(of:Set(RailwayPostcardTicket.classes)),
              PaperCatalog.matches("ＹＷ").first?[1] == "硬卧", PaperCatalog.matches("D").first?[1] == "优选一等座",
              PaperCatalog.matches("天山号").count == 4, PaperCatalog.matches("gaobao").first?[1]=="高级软卧",
              sample.notice == "买票请到12306 发货请到95306", sample.secondNotice == "中国铁路祝您旅途愉快"
        else { throw DataError.invalid("随包席别、别名或默认提示有误") }
        for name in RailwayPostcardTicket.classes {
            sample.selectClass(name)
            guard !sample.seatLabel.isEmpty, sample.qrText(for:journey,receipt:true).contains("席别："+name+"\n")
            else { throw DataError.invalid("席别未印入票面文字码：\(name)") }
        }
        sample.selectClass("自由席")
        guard sample.seatLabel=="不对号入座" else { throw DataError.invalid("自由席座号错误") }
        sample.ticketNumber="AB123456789"; sample.fullSuffix=true
        guard sample.serialNumber.hasSuffix("AB123456789") else { throw DataError.invalid("完整上票号未联动") }
        sample.ticketNumber="17";sample.fullSuffix=false
        guard sample.serialNumber.hasSuffix("17") else { throw DataError.invalid("短票号未联动") }
        guard sample.middleCode == TicketSaleCode.generate(seed: TicketSaleCode.seed(origin: journey.from, destination: journey.to,
                                                                                    date: journey.date, train: journey.train))
        else { throw DataError.invalid("行程未决定售票方式与窗口码") }
        sample.middleCode="00010";sample.middleCodeEdited=true
        sample.printStationCode="12345";sample.issueDate="2026-10-15";sample.ticketNumber="A000007"
        guard sample.serialNumber=="12345000101015A000007" else { throw DataError.invalid("发售日期和乘车日期未区分") }
        sample.dateCode="1101"
        guard sample.serialNumber=="12345000101101A000007" else { throw DataError.invalid("发售日期码覆盖失败") }
        sample.dateCode="";sample.issueDate=""
        guard sample.serialNumber=="12345000101126A000007" else { throw DataError.invalid("票面日期默认值错误") }
        sample.printStationCode="1234"
        guard sample.serialNumber.isEmpty, sample.serialValidationMessage != nil else { throw DataError.invalid("无效站码未提示") }
        sample.linkNumbers(false);sample.manualSerial="手填原票号";sample.randomizeNumbers()
        guard sample.serialNumber=="手填原票号" else { throw DataError.invalid("无效组成覆盖手填票号") }
        sample.linkNumbers(true);sample.printStationCode="12345";sample.middleCode="bad"
        guard sample.serialNumber.isEmpty else { throw DataError.invalid("无效中间代码未提示") }
        sample.middleCode="00010";sample.issueDate="2026-02-30"
        guard sample.serialNumber.isEmpty else { throw DataError.invalid("无效发售日期未提示") }
        sample.issueDate="";sample.dateCode="123"
        guard sample.serialNumber.isEmpty else { throw DataError.invalid("无效日期码未提示") }
        sample.dateCode="";sample.ticketNumber=""
        guard sample.serialNumber.isEmpty else { throw DataError.invalid("空上票号未提示") }
        sample.ticketNumber="A000007";sample.linkNumbers(false)
        guard sample.serialNumber=="手填原票号" else { throw DataError.invalid("切换联动丢失手填票号") }
        sample.linkNumbers(true)
        sample.marks=["网","孩"]
        for kind in RailwayPostcardTicket.Kind.allCases {
            sample.selectKind(kind)
            guard sample.orderedMarks.contains("网")==kind.travel else { throw DataError.invalid("购票标记适用范围错误") }
        }
        sample.selectKind(.refund)
        guard sample.fifth=="退票费",sample.sixth=="仅供报销使用" else { throw DataError.invalid("退票费用语行位错误") }
        sample.document="JM";sample.identityNumber="123456789012345678"
        guard sample.maskedID=="1234567890****5678" else { throw DataError.invalid("居民身份证遮挡位置错误") }
        sample.named=false
        guard !sample.qrText(for:journey,receipt:true).contains("证件："), sample.documentLabel.isEmpty else {
            throw DataError.invalid("非实名票含证件")
        }
        // Exercise independent edits on the same ticket. Compare drawn pixels by
        // region so QR, train, and regular numerals cannot mask a wiring error.
        sample.selectKind(.receipt);sample.fare="77.70";sample.checkNumber="7"
        var normal=PaperType(), train=normal
        guard let square = PaperCatalog.digits["body"]?["0"], PaperCatalog.digits["train"]?.count==10,
              PaperCatalog.digits["body"]?.count==10 else { throw DataError.invalid("缺少数字字形") }
        normal.overrides["body7"]=square;train.overrides["train7"]=square
        func render(_ type: PaperType, _ sample:RailwayPostcardTicket) throws -> CGImage {
            let art=ReferenceTicketFace(blue:true,receipt:true,ticket:sample,journey:journey,shareCode:nil,typeOverride:type)
            let renderer=ImageRenderer(content:art.environment(\.colorScheme,.light));renderer.scale=2
            guard let image=renderer.cgImage else { throw DataError.invalid("字形测试渲染失败") };return image
        }
        func ink(_ image:CGImage,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) throws -> [UInt8] {
            let scale=CGFloat(image.height)/404
            guard let crop=image.cropping(to:CGRect(x:x*scale,y:y*scale,width:w*scale,height:h*scale).integral),
                  let ctx = CGContext(data:nil,width:crop.width,height:crop.height,bitsPerComponent:8,
                    bytesPerRow:crop.width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
                  let pixels = ctx.data?.assumingMemoryBound(to:UInt8.self)
            else { throw DataError.invalid("数字检查区域越界") }
            let box = CGRect(x:0,y:0,width:crop.width,height:crop.height)
            ctx.setFillColor(gray:1,alpha:1);ctx.fill(box);ctx.draw(crop,in:box)
            // Compare printed ink only. Gradient dithering and PNG metadata vary by renderer.
            return UnsafeBufferPointer(start:pixels,count:crop.width*crop.height).map { $0 < 128 ? 1 : 0 }
        }
        let original=try render(PaperType(),sample),regular=try render(normal,sample),service=try render(train,sample)
        func countChanges(_ left:[UInt8],_ right:[UInt8]) -> Int {
            zip(left,right).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
        }
        for (label,box,changed,unchanged) in [
            ("票价", CGRect(x:25,y:165,width:160,height:35), regular, service),
            ("车次", CGRect(x:250,y:45,width:140,height:52), service, regular)
        ] {
            let a = try ink(original,box.minX,box.minY,box.width,box.height)
            let delta = countChanges(a,try ink(changed,box.minX,box.minY,box.width,box.height))
            let other = countChanges(a,try ink(unchanged,box.minX,box.minY,box.width,box.height))
            guard delta > 25, other <= 4 else {
                throw DataError.invalid("\(label)字形检查失败：本组 \(delta) 像素，另一组 \(other) 像素")
            }
        }
        guard PaperType.read(try JSONEncoder().encode(train))==train else { throw DataError.invalid("编辑字形未能序列化") }
        try PostcardOutput.png.encode(original).write(to:directory.appendingPathComponent("default-paper.png"))
        sample.back=true;sample.stripe=true
        let back=ImageRenderer(content:ReferenceTicketFace(blue:false,receipt:false,ticket:sample,journey:journey,shareCode:nil))
        back.scale=2
        if let image=back.cgImage { try PostcardOutput.png.encode(image).write(to:directory.appendingPathComponent("red-back.png")) }
    }

    private static func verifyProfilesAndInk(in folder: URL) throws {
        let identity = try TicketPassengerIdentity(name:"合成甲",number:"TEST-PASSPORT-83",document:"HZ")
        var t = RailwayPostcardTicket()
        t.selectKind(.receipt)
        let applied=t.withDefaultPassenger(identity)
        guard applied.shownPassenger=="合成甲", applied.maskedID=="TESTPASSPORT**",
              t.withDefaultPassenger(nil).shownPassenger.isEmpty else { throw DataError.invalid("密码本默认值或脱敏错误") }
        t.passengerName="自填"; guard t.withDefaultPassenger(identity).identityNumber.isEmpty else { throw DataError.invalid("混入默认乘客") }
        t.passengerName="";t.named=false
        guard t.withDefaultPassenger(identity).identityNumber.isEmpty else { throw DataError.invalid("非实名票读取默认乘客") }
        t.named=true;t.selectKind(.ride)
        guard t.withDefaultPassenger(identity).shownPassenger=="合成甲" else { throw DataError.invalid("实名乘车票未读取本人资料") }
        t.document="JM";t.date="2025-03-04";t.issueDate="2025-03-03";t.ticketNumber="TEST1234567"
        guard t.printedDocument(blue:true)=="JM" else { throw DataError.invalid("无发售处的蓝票遗漏 JM") }
        t.setPrintStation("上海自售")
        guard t.printedIssuer=="上海自售", t.serialNumber=="306710001003031234567",
              t.printedDocument(blue:true).isEmpty,t.printedDocument(blue:false)=="JM" else { throw DataError.invalid("异地出票／自售／JM 排版错误") }
        t.document="HZ";t.region="abc"
        guard t.printedDocument(blue:true)=="HZABC" else { throw DataError.invalid("护照地区码错误") }
        t.issuer="自填发售处";guard t.printedIssuer=="自填发售处" else { throw DataError.invalid("手填发售处被覆盖") }
        t.issuer="";t.setPrintStation("北京西");t.document="";t.region=""
        t.originLatin="Jiadong";t.destinationLatin="Yinan";t.notice="";t.secondNotice="";t.framed=false
        guard PaperCatalog.letters.count==26 else { throw DataError.invalid("车次字母轮廓不全") }
        for ink in PaperType.BottomInk.allCases {
            var type=PaperType(); type.bottomInk=ink
            for (label,doc,blue,issuer) in [("none","",false,""),("jm","JM",false,""),("hz","HZ",false,""),("blue-jm","JM",true,"北京西售")] {
                var sample=t; sample.document=doc; sample.region=doc=="HZ" ? "ABC" : ""; sample.issuer=issuer
                let art=ReferenceTicketFace(blue:blue,receipt:false,ticket:sample,journey:RailJourney(date:t.date,train:"D3759",from:"甲东",to:"乙南",departure:"15:06"),shareCode:nil,typeOverride:type)
                let renderer=ImageRenderer(content:art.environment(\.colorScheme,.light));renderer.scale=2
                guard let image=renderer.cgImage else { throw DataError.invalid("下票号对照导出失败") }
                try PostcardOutput.png.encode(image).write(to:folder.appendingPathComponent("serial-\(ink.rawValue)-\(label).png"))
            }
        }
        for (train,time,compact) in [("D3759","15:06",false),("K8418","08:43",true),("G7248","13:14",false),("1461","20:29",true)] {
            var type=PaperType();type.bottomInk=compact ? .compact : .tall
            let ride=RailJourney(date:t.date,train:train,from:"甲东",to:"乙南",departure:time)
            let art=ReferenceTicketFace(blue:true,receipt:true,ticket:t,journey:ride,shareCode:nil,typeOverride:type)
            let renderer=ImageRenderer(content:art.environment(\.colorScheme,.light));renderer.scale=2
            guard let image=renderer.cgImage else { throw DataError.invalid("原生车次字样导出失败") }
            try PostcardOutput.png.encode(image).write(to:folder.appendingPathComponent("native-\(train).png"))
        }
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
