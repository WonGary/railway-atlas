import Foundation
import RailwayCore
import CSQLite

enum PassportEvidenceChecks {
    static func run() throws {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ label: String) throws {
            guard condition() else { throw DataError.invalid("Passport evidence: \(label)") }
            count += 1
        }
        let points = """
        乘车日期：2025-04-06
        车次：G123 发站：甲东站 到站：乙南站
        入账日期：2025-04-08
        乘车日期：2025-04-09
        车次：D321
        丙东 → 丁北
        """
        var rides = PassportEvidence.extract(points, source: .points).rides
        try check(rides.count == 2, "two detail cards")
        try check(rides[0].date == "2025-04-06" && rides[0].from == "甲东" && rides[0].to == "乙南", "service date and labelled stations")
        try check(rides[1].train == "D321" && rides[1].to == "丁北", "second record boundary")
        try check(rides.allSatisfy { $0.status == .needsReview && $0.departure.isEmpty }, "no guessed boarding or time")
        let tsv = "到账日期\t车次\t到站\t乘车日期\t发站\t积分\t订单号\n2025-04-08\tG123\t乙南\t2025-04-06\t甲东\t500\tPRIVATE"
        let table = PassportEvidence.extract(tsv, source: .points).rides
        try check(table.count == 1 && table[0].duplicateKey == rides[0].duplicateKey && table[0].note.isEmpty, "table/PII")
        try check(PassportEvidence.unique(rides + table).count == 2, "overlapping captures")
        try check(rides.allSatisfy { $0.passengerOwner == .unknown && !$0.allowsPersonalFootprint }, "unattributed points")
        for i in rides.indices { rides[i].setPassenger(.mine) } // following fixtures explicitly confirmed by the user
        try check(PassportEvidence.extract("入账日期：2025-04-08 G123 甲东→乙南", source: .points).rides.isEmpty, "account date")
        try check(PassportEvidence.extract("入账日期\n2025-04-08\n车次 G123\n甲东→乙南", source: .points).rides.isEmpty, "OCR split account date")
        let splitDate = PassportEvidence.extract("乘车日期\n2025-04-06\n入账日期\n2025-04-08\n车次 G123\n甲东→乙南", source: .points)
        try check(splitDate.rides.first?.date == "2025-04-06", "OCR service date before accounting date")
        try check(PassportEvidence.extract("乘车日期：2025-04-06 G123 甲东→乙南 积分过期", source: .points).rides.isEmpty, "non-ride points")
        try check(PassportEvidence.extract("2025-04-06 航班号：CZ319 甲机场→乙机场", source: .umetrip).rides.isEmpty, "flight")
        try check(PassportEvidence.extract("04月06日 G123 甲东→乙南", source: .points).rides.isEmpty, "missing year")
        try check(PassportEvidence.extract("2025-04-06 G123 甲东→乙南\n2025-04-09 D321 丙东→丁北", source: .umetrip).rides.count == 2, "two railway itinerary rows")
        try check(PassportEvidence.extract("2025-04-06 G123 甲东→乙南\nG555 甲东→丁北", source: .points).rides.isEmpty, "mixed services")
        let numeric = PassportEvidence.extract("乘车日期\t车次\t发站\t到站\n2025-04-06\t1461\t甲东\t乙南", source: .points)
        try check(numeric.rides.first?.train == "1461", "numeric service with explicit column")
        var ticket = rides[0]; ticket.to = ""; ticket.departure = "06:10"; ticket.note = "RA-QA"
        let filled = PassportEvidence.reconcile(book: [ticket], evidence: [rides[0], rides[0]])
        try check(filled.filled == 1 && filled.drafts[0].id == ticket.id && filled.drafts[0].to == "乙南"
                  && filled.drafts[0].status == .needsReview && filled.drafts[0].note.contains("12306 积分明细"), "one match, preserved card ID and source")
        var collision = rides[0]; collision.to = "戊北"
        let different = PassportEvidence.reconcile(book: [ticket], evidence: [rides[0], collision])
        try check(different.filled == 0 && different.drafts[0].to.isEmpty && different.options[ticket.id]?.count == 2, "two destinations")
        var second = ticket; second.id = UUID()
        let ambiguous = PassportEvidence.reconcile(book: [ticket, second], evidence: [rides[0]])
        try check(ambiguous.filled == 0 && ambiguous.options.count == 2, "one record cannot fill two tickets")
        var conflict = rides[0]; conflict.departure = "06:15"
        try check(PassportEvidence.reconcile(book: [ticket], evidence: [conflict]).unmatched == 1, "contradictory time")
        try check(PassportEvidence.reconcile(book: [rides[0]], evidence: [collision]).drafts == [rides[0]], "known destination preserved")
        for (raw,kind,code,label) in [
            ("17B","二等座","017B","17B"),("017a","软卧代软座","017a","17a"),("13b","硬卧代硬座","013b","13b"),
            ("0031","硬卧","0031","3号下铺"),("31","硬卧","0031","3号下铺"),("8上铺","动卧","0083","8号上铺"),
            ("0083","二等双软","0083","8号上铺"),("20中","硬卧","0202","20号中铺"),("下铺","","","下铺"),
            ("31","硬座","","31号"),("109","硬座","","109号"),("31","","","31"),("无座","二等座","","无座"),
            ("3号下铺","硬卧","0031","3号下铺"),("03下","二等卧","0031","3号下铺"),("０１７ａ","","017a","17a")] {
            let p = PassportSeat.read(raw,seatClass:kind)
            try check(p.code == code && p.label == label,"seat \(raw) / \(kind)")
        }
        let input = "乘车日期,车次,发站,到站,席别,车厢号,座位号,车票属性,票价（元）,计价依据,核对决定,乘车人归属\n2025/4/6,G123,甲东,乙南,硬卧,03,31,学生票,12.5,按积分估价,,本人\n2025/4/7,G123,乙南,丙西,硬座,03,31,,,,排除,本人"
        let exact = PassportEvidence.extract(input,source:.points).rides
        let general = try JourneyImport.csv(input)
        if let path = ProcessInfo.processInfo.environment["ATLAS_POINTS_FIXTURES"] {
            let legacy = ProcessInfo.processInfo.environment["ATLAS_PREVIOUS_LEDGER"] != nil
            for file in ["ledger.csv","passport.csv"] + (legacy ? ["older-ledger.csv","older-candidates.csv"] : []) {
                let bytes = try Data(contentsOf:URL(fileURLWithPath:path).appendingPathComponent(file))
                let text = try JourneyImport.tableText(bytes)
                for candidates in [try JourneyImport.csv(text), PassportEvidence.extract(text,source:.points).rides] {
                    try check(candidates.filter(\.allowsPersonalFootprint).map(\.train) == ["G123","K12","G125","D99","D7","D8"],"personal candidates: \(file)")
                    try check(candidates.filter { !$0.allowsPersonalFootprint }.compactMap(\.passengerOwner) == (file.hasSuffix("ledger.csv") ? [.other,.unknown] : []),"other and unresolved ledger tickets: \(file)")
                    try check(candidates.suffix(2).map { $0.ticket?.seat } == ["17A","17a"] &&
                              candidates.suffix(2).map { $0.ticket?.fare } == ["0.0",""],"seat case and blank/zero fare")
                }
            }
        }
        let tab = "date\tfrom\tto\ttrain\n2025-01-02\t甲\t乙\tD1"
        for (bom,codec) in [([UInt8](arrayLiteral:255,254),String.Encoding.utf16LittleEndian),
                            ([UInt8](arrayLiteral:254,255),String.Encoding.utf16BigEndian)] {
            let decoded = try JourneyImport.tableText(Data(bom) + tab.data(using:codec)!)
            let imported = try JourneyImport.csv(decoded)
            try check(imported.first?.to == "乙","UTF-16 tabular file")
        }
        try check((try? JourneyImport.tableText(Data([0xff,0xfe,0x64]))) == nil,"truncated spreadsheet")
        try check(exact.count == 1 && general.count == 1 && exact[0].ticket == general[0].ticket && general[0].date == "2025-04-06","both imports and exclusions")
        try check(exact[0].ticket?.place.code == "0031" && exact[0].ticket?.attribute == "学生票" &&
                  exact[0].ticket?.seat == "31" && exact[0].ticket?.fare == "12.5","raw and interpreted fields")
        let merged = PassportEvidence.reconcile(book:[ticket],evidence:exact)
        try check(merged.filled == 1 && merged.ticketFilled == 1 && merged.drafts[0].ticket == exact[0].ticket,"book keeps seat")
        var old = exact[0]; old.ticket = nil; old.status = .travelled
        let updates = PassportEvidence.ticketUpdates(book:[old],evidence:exact)
        try check(updates.count == 1 && updates[0].id == old.id && updates[0].status == .travelled,"existing update retains id and travel status")
        var other = exact[0]; other.ticket?.seat = "0083"
        try check(PassportEvidence.ticketUpdates(book:[old],evidence:exact+[other]).isEmpty,"two seats cannot fill one ride")
        try check(PassportEvidence.ticketUpdates(book:exact,evidence:[other]).isEmpty,"no seat overwrite")
        let restored = try RailJourneyArchive.decode(RailJourneyArchive(journeys:exact).encode()).journeys
        try check(restored == exact,"JSON backup preserves raw ticket")
        let ledger = "乘车日期,车次,发站,到站,积分项目,座位号,乘车人归属,核对决定,乘车人\n2025-04-06,G123,甲东,乙南,兑换车票,017a,非本人,保留,测试乘客\n2025-04-06,G123,甲东,乙南,兑换车票,017B,本人,保留,虚构姓名\n2025-04-07,G123,甲东,乙南,兑换车票,018A,,,测*"
        let shares = try JourneyImport.csv(ledger)
        let structured = PassportEvidence.extract(ledger, source: .points).rides
        try check(shares.map(\.passengerOwner) == [.other,.mine,.unknown] && structured.map(\.passengerOwner) == shares.map(\.passengerOwner), "all-ledger import separates redemption passengers")
        let confirmed = shares.map { r in var r = r; r.status = .travelled; return r }
        try check(confirmed.filter(\.isPersonalTravel).map(\.ticket?.seat) == ["017B"], "gift and unknown never become personal through status")
        let archive = try RailJourneyArchive(journeys: confirmed).encode()
        try check(!String(decoding: archive, as: UTF8.self).contains("测试乘客") && !String(decoding:archive,as:UTF8.self).contains("虚构姓名"), "raw names discarded")
        var legacy = old; legacy.ticket = PassportTicket(); legacy.ticket?.basis = "兑换支出绝对值 ÷ 100；非现金实付"
        try check(!legacy.isPersonalTravel && legacy.passengerOwner == .unknown, "legacy redemption quarantined without edit")
        let resolved = PassportEvidence.ownershipUpdates(book: [legacy], evidence: [confirmed[0]])
        try check(resolved.count == 1 && resolved[0].id == legacy.id && resolved[0].passengerOwner == .other && resolved[0].status == .travelled && resolved[0].ticket?.seat == "", "ownership-only in-place preview")
        try check(PassportEvidence.ownershipUpdates(book:[legacy],evidence:confirmed).isEmpty, "same route, two riders never auto-resolve")
        var both=Array(confirmed.prefix(2))
        for i in both.indices {both[i].ticket?.coach="03";both[i].setPassenger(.unknown)}
        var detailed=Array(confirmed.prefix(2))
        for i in detailed.indices {detailed[i].ticket?.coach="３"}
        let separated=PassportEvidence.ownershipUpdates(book:both,evidence:detailed.reversed())
        var expected=both;expected[0].setPassenger(.other);expected[1].setPassenger(.mine)
        try check(separated==expected,"two riders in the same coach, preserve seat case and every other field despite reversed CSV order")
        var mixed=both;mixed[0].setPassenger(.mine)
        try check(PassportEvidence.ownershipUpdates(book:mixed,evidence:detailed)==[expected[1]],"do not override a previous ownership confirmation")
        let diff = PassportEvidence.ownershipReview(book:mixed,evidence:detailed.reversed())
        try check(diff.map(\.id)==mixed.map(\.id) && diff.map(\.needsExplicitChoice)==[true,false], "gift disagrees with prior mine, unchecked; unknown owner can be filled")
        try check(PassportEvidence.reviewedOwners(book:mixed,evidence:detailed,preview:diff,selected:[mixed[1].id])==[expected[1]], "default selection leaves prior owner's record intact")
        try check(PassportEvidence.reviewedOwners(book:mixed,evidence:detailed,preview:diff,selected:[mixed[0].id])==[expected[0]], "only selected gift changes; preserve manual status, seat, fare, notes and ID")
        try check(PassportEvidence.reviewedOwners(book:mixed,evidence:detailed,preview:diff,selected:[])==nil &&
                  PassportEvidence.reviewedOwners(book:mixed,evidence:detailed,preview:diff,selected:[UUID()])==nil, "empty or unrelated selection cannot commit")
        var changed = mixed; changed[0].note += "（已修改）"
        try check(PassportEvidence.reviewedOwners(book:changed,evidence:detailed,preview:diff,selected:[mixed[0].id])==nil,"reject stale book preview")
        var lost = detailed; lost[0].setPassenger(.unknown)
        try check(PassportEvidence.reviewedOwners(book:mixed,evidence:lost,preview:diff,selected:[mixed[0].id])==nil,"masked evidence cannot confirm an earlier preview")
        try check(PassportEvidence.ownershipReview(book:expected,evidence:detailed).isEmpty,"no changes proposed when already consistent")
        var reverse = detailed; reverse[0].setPassenger(.mine)
        let rev = PassportEvidence.ownershipReview(book:expected,evidence:reverse)
        try check(rev.count==1 && rev[0].needsExplicitChoice && rev[0].owner == .mine, "other to mine also requires individual opt-in")
        try check(PassportEvidence.ownershipReview(book:[mixed[0]],evidence:detailed).isEmpty,"no conflict suggestion on an ambiguous shared booking")
        var uncertain=detailed;uncertain[0].ticket?.seat="017B"
        try check(PassportEvidence.ownershipUpdates(book:both,evidence:uncertain).isEmpty,"duplicate incoming seat")
        uncertain=detailed;uncertain[0].ticket?.coach=""
        try check(PassportEvidence.ownershipUpdates(book:both,evidence:uncertain).isEmpty,"shared trip without a coach")
        uncertain=detailed;uncertain[1].ticket?.seat="017b"
        try check(PassportEvidence.ownershipUpdates(book:both,evidence:uncertain).isEmpty,"a lower-case sleeper seat is not an upper-case chair")
        uncertain=detailed;uncertain[0].setPassenger(.unknown)
        try check(PassportEvidence.ownershipUpdates(book:both,evidence:uncertain)==[expected[1]],"masked name cannot identify its holder")
        uncertain=detailed;uncertain[0].ticket?.seat="无座";var standing=both;standing[0].ticket?.seat="无座"
        try check(PassportEvidence.ownershipUpdates(book:standing,evidence:uncertain).isEmpty,"standing ticket is not a seat identity")
        var duplicate=both;duplicate[0].ticket?.seat="017B"
        try check(PassportEvidence.ownershipUpdates(book:duplicate,evidence:detailed).isEmpty,"duplicate existing seat")
        let fields = "乘车日期,车次,发站,到站,积分项目,车厢号,乘车人姓名,乘车人归属\n"
        let fake = "2025-04-06,G123,甲东,乙南,兑换车票,"
        func fromStatement(_ s:String,_ name:String="虚构甲") -> [RailJourney] {
            PassportEvidence.extract(fields+s,source:.points,personalName:name).rides
        }
        let two = fromStatement(fake+"3,虚构乙,\n"+fake+"４,虚构甲,")
        try check(two.map(\.passengerOwner) == [.other,.mine],"compare named passenger on each ticket, not the purchaser")
        try check(!two.contains(where:\.isPersonalTravel),"an own redemption still needs confirmation of travel")
        let encoded = String(decoding:try JSONEncoder().encode(two),as:UTF8.self)
        try check(!encoded.contains("虚构") && !encoded.contains("乘车人姓名"),"passenger names absent from serialized records")
        let unknowns = ["", "张*", "李××", "某甲", "未显示", "XXX", "王x", "待核对", "本人", "旅客", "null", "甲·"]
        for value in unknowns {
            try check(fromStatement(fake+"03,"+value+",").first?.passengerOwner == .unknown,"masked or unavailable name")
        }
        try check(fromStatement(fake+"03,虚构乙,本人").first?.passengerOwner == .unknown,"disagreement with explicit ownership")
        try check(fromStatement(fake+"03,虚构甲,待核对").first?.passengerOwner == .unknown,"do not erase explicit review")
        try check(fromStatement(fake+"03,虚构甲,","").first?.passengerOwner == .unknown,"never infer name from frequency")
        try check(fromStatement(fake+"03,虚构甲,非本人","").first?.passengerOwner == .other,"existing ownership-only CSV")
        try check(fromStatement(fake+"03,张*,本人").first?.passengerOwner == .unknown,"masked ticket must not inherit a stale owner flag")
        let dual=fields.trimmingCharacters(in:.newlines)+",乘客姓名\n"+fake+"03,虚构甲,本人,虚构乙"
        try check(PassportEvidence.extract(dual,source:.points,personalName:"虚构甲").rides.first?.passengerOwner == .unknown,"conflicting nonempty passenger columns veto existing ownership")
        try check(fromStatement(fake+"03,,非本人").first?.passengerOwner == .other,"honor exports containing only an ownership decision")
        for label in ["乘车人姓名","乘客姓名","旅客姓名"] {
            let only=try JourneyImport.csv("日期,车次,发站,到站,\(label)\n2025-04-06,G123,测试甲,测试乙,虚构甲")
            try check(only.first?.passengerOwner == .unknown,"uncompared raw passenger column remains pending in generic CSV")
        }
        try check(fromStatement(fake+"03,Ａnna Smith,","anna smith").first?.passengerOwner == .mine,"compatibility characters")
        let purchaserOnly = fields.replacingOccurrences(of:"乘车人姓名",with:"兑换人姓名")+fake+"3,虚构甲,"
        try check(PassportEvidence.extract(purchaserOnly,source:.points,personalName:"虚构甲").rides.first?.passengerOwner == .unknown,"do not compare the redeemer's name")
        let card = "积分兑换车票\n乘车日期：2025-04-06\n车次：G123\n发站：甲东\n到站：乙南"
        func pasted(_ raw:String,_ name:String="虚构甲")->[RailJourney] {
            PassportEvidence.extract(raw,source:.points,personalName:name).rides
        }
        let mine=pasted("兑换人：虚构乙\n乘车人：虚构甲\n"+card)
        let gift=pasted(card+"\n账户姓名：虚构甲；乘车人姓名: 虚构乙")
        try check(mine.count==1 && mine[0].passengerOwner == .mine && !mine[0].isPersonalTravel,"named single pasted ticket before the date")
        try check(gift.count==1 && gift[0].passengerOwner == .other && gift[0].isPointsRedemption,"gift after the date belongs to its passenger")
        let cardBytes=String(decoding:try JSONEncoder().encode(mine+gift),as:UTF8.self)
        try check(!cardBytes.contains("虚构") && mine[0].note.isEmpty && gift[0].note.isEmpty,"pasted names do not persist")
        for line in ["兑换人：虚构甲","受让人：虚构甲","乘车人：虚*","乘车人：","备注：乘车人：虚构甲",
                     "乘车人：虚构甲\n乘车人：虚构甲","乘车人：虚构甲\n乘车人：虚构乙","乘车人：虚构甲\n附录 旅客姓名：虚构乙"] {
            try check(pasted(card+"\n"+line).first?.passengerOwner == .unknown,"ambiguous or unlabelled paste")
        }
        try check(pasted(card+"\n旅客姓名：虚构甲","").first?.passengerOwner == .unknown,"no chosen reference name")
        let twoCards=pasted("乘车人：虚构乙\n"+card+"\n乘车人：虚构甲\n"+card)
        try check(twoCards.count==2 && twoCards.allSatisfy{$0.passengerOwner == .unknown},"names above dates cannot cross pasted tickets")
        try check(pasted(card+"\n乘车人：虚构甲\n车次：G123").first?.passengerOwner == .unknown,"duplicate train labels in pasted evidence")
        var cars=both;cars[1].ticket?.coach="04"
        var carExpected=cars;carExpected[0].setPassenger(.other);carExpected[1].setPassenger(.mine)
        try check(PassportEvidence.ownershipUpdates(book:cars,evidence:two.reversed())==carExpected,"different unique coaches without seat numbers; retain typed seats")
        var sameCar=two;sameCar[1].ticket?.coach="3"
        try check(PassportEvidence.ownershipUpdates(book:both,evidence:sameCar).isEmpty,"same coach without seats stays unresolved")
        var conflictSeats=two;conflictSeats[0].ticket?.seat="017B"
        try check(PassportEvidence.ownershipUpdates(book:cars,evidence:conflictSeats)==[carExpected[1]],"unique coach does not override conflicting seat")
        var missingCar=two;missingCar[0].ticket?.coach=""
        try check(PassportEvidence.ownershipUpdates(book:cars,evidence:missingCar).isEmpty,"mismatched manifests are not aligned by list order")
        let twins=fromStatement(fake+"03,虚构乙,\n"+fake+"03,虚构乙,")
        let firstRead=PassportEvidence.mergeBatch([],twins)
        try check(firstRead.count==2 && PassportEvidence.mergeBatch(firstRead,twins)==firstRead,"preserve statement multiplicity, including after a second read")
        try check(PassportEvidence.ownershipUpdates(book:[both[0]],evidence:firstRead).isEmpty,"do not attribute two indistinguishable tickets to one record")
        try check(PassportEvidence.ticketUpdates(book: [old], evidence:[confirmed[0]]).isEmpty && PassportEvidence.reconcile(book:[ticket],evidence:[confirmed[0]]).filled == 0, "gift never fills personal seat or station")
        try check(old.isPersonalTravel && shares[1].status == .needsReview, "existing confirmation preserved and redemption not proof of travel")
        // Construct a v1 database from a fresh synthetic snapshot and migrate only on a successful write.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("old.railwaydb")
        try RailwayPassportDatabase.replaceJourneys([old],at:url)
        var db: OpaquePointer?
        let opened = sqlite3_open(url.path,&db)
        let migrationSQL = "ALTER TABLE passport_journeys DROP COLUMN manual_routes_json; ALTER TABLE passport_journeys DROP COLUMN ticket_json; PRAGMA user_version=1; UPDATE atlas_meta SET value='1' WHERE key='schema_version';"
        let rc = opened == SQLITE_OK ? sqlite3_exec(db,migrationSQL,nil,nil,nil) : opened
        sqlite3_close(db); try check(rc == SQLITE_OK,"synthetic v1 fixture")
        let before = try RailwayPassportDatabase.readJourneys(at:url)
        let v1 = try RailwayPassportDatabase.summary(at:url)
        try check(before == [old] && v1.schemaVersion == 1,"read-only v1 stays v1")
        let v2 = try RailwayPassportDatabase.replaceJourneys(updates,at:url,expecting:before)
        let reopened = try RailwayPassportDatabase.readJourneys(at:url)
        try check(v2.schemaVersion == RailwayPassportDatabase.schemaVersion && reopened == updates,"v1 upgrade and reopen")
        try RailwayPassportDatabase.replaceJourneys(confirmed,at:url,expecting:reopened)
        let reopenedOwners = try RailwayPassportDatabase.readJourneys(at:url)
        try check(RailwayPassportDatabase.sameJourneys(confirmed,reopenedOwners), "all passenger classes and seat case survive SQLite")
        print("PASS \(count) passport evidence and seat checks")
    }
}
