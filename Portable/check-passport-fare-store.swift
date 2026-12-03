import Foundation
import RailwayCore

@main enum FareStoreChecks {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-fare-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = JourneyStore(directory: root)
        func check(_ ok: Bool, _ label: String) throws { if !ok { throw DataError.invalid(label) } }
        let blank = RailJourney(date: "2025-01-18", train: "G123", from: "甲东", to: "乙南", status: .travelled, note: "虚构票")
        let priced = try blank.applyingFare(" ０９８．５０ ").unwrap("新增半元票")
        try check(priced.ticket?.fare == "98.5" && priced.ticket?.fareSource == "手填" && store.save(priced), "新增保存")
        try check(blank.applyingFare("") == blank && blank.applyingFare("0")?.ticket?.fare == "0", "空白与零")
        try check(["-1", "abc", "2.555", "1e2", "10元", "1.2.3"].allSatisfy { blank.applyingFare($0) == nil }, "格式校验")
        var imported = blank; imported.id = UUID()
        var t = PassportTicket(); t.coach = "03"; t.seatClass = "硬卧代硬座"; t.seat = "017a"; t.attribute = "学生票"
        t.basis = "兑换支出绝对值 ÷ 100；历史明细"; t.fare = "88.50"; imported.ticket = t
        try check(store.save(imported) && imported.passengerOwner == .unknown && !imported.isPersonalTravel, "旧式兑换票")
        let first = try priced.applyingFare("125.5").unwrap("首行票价"), second = try imported.applyingFare("0").unwrap("第二行零元")
        try check(store.saveLedgerRows([(priced,first),(imported,second)]), "连续编辑事务")
        let checkRows = try RailwayPassportDatabase.readJourneys(at:store.databaseFile)
        try check(checkRows.contains(first) && checkRows.contains(second),"重新读取不同票价")
        try check(!store.saveLedgerRows([(priced,first),(second,imported)]),"过期行拒绝整批")
        try check(store.saveLedgerRows([(first,priced),(second,imported)]),"复原测试票")
        try check(imported.applyingFare("88.5") == imported, "等值不改来源")
        var unparsed = imported; unparsed.ticket?.fare = "票面不清"
        try check(unparsed.applyingFare("票面不清") == unparsed, "非标准旧票价原样保留")
        try check(store.saveFare("75.05", for: imported), "改已有价格")
        var expected = imported; expected.ticket?.fare = "75.05"; expected.ticket?.fareSource = "手填"
        try check(store.journeys.contains(expected) && store.travelled.map(\.id) == [priced.id], "只改选中票的金额和来源")
        try check(!store.saveFare("45", for: imported), "拒绝旧预览")
        try check(store.saveFare("0", for: expected), "可写零元")
        expected.ticket?.fare = "0"
        try check(store.saveFare("", for: expected), "可清空")
        expected.ticket?.fare = ""
        var supplied = priced; supplied.ticket?.fare = "120"; supplied.ticket?.fareSource = nil; supplied.ticket?.basis = "积分推算"
        try check(PassportEvidence.ticketUpdates(book: [priced], evidence: [supplied]).isEmpty, "重复导入不盖手填价")
        let cleared = try priced.applyingFare("").unwrap("本人票清空")
        try check(PassportEvidence.ticketUpdates(book: [cleared], evidence: [supplied]).isEmpty, "重复导入不填回已清空的价格")
        var missing = blank; missing.id = UUID(); missing.date = "2025-01-19"
        try check(store.save(missing) && store.saveFare("12.5", for: missing), "给无票面记录补价")
        let filled = try missing.applyingFare("12.5").unwrap("补填半元")
        try check(!store.saveFare("-10", for: filled), "不写入负价")
        let all = [priced, expected, filled]
        let reopened = JourneyStore(directory: root)
        try check(RailwayPassportDatabase.sameJourneys(reopened.journeys, all), "SQLite 重开")
        let json = try RailJourneyArchive.decode(Data(contentsOf: reopened.file))
        try check(RailwayPassportDatabase.sameJourneys(json.journeys, all), "JSON 回读")
        let backup = root.appendingPathComponent("export.railwaydb")
        try reopened.databaseData().write(to: backup)
        let exported = try RailwayPassportDatabase.readJourneys(at: backup)
        try check(RailwayPassportDatabase.sameJourneys(exported, all), "数据库导出")
        let csv = "date,train,from,to,票价（元）,票价录入方式,计价依据\n2025-01-18,G123,甲东,乙南,0,手填,兑换支出绝对值 ÷ 100"
        let csvRide = try JourneyImport.csv(csv).first.unwrap("CSV")
        try check(csvRide.ticket?.fare == "0" && csvRide.ticket?.fareSource == "手填" && csvRide.passengerOwner == .unknown, "CSV 来源与归属")
        print("PASS：新增、补价、等值保留来源、半元、零元、清空、非法输入、同程两人、重复导入、过期预览、数据库/JSON 回读和导出。")
    }
}

private extension Optional {
    func unwrap(_ label: String) throws -> Wrapped {
        guard let value = self else { throw DataError.invalid(label) }
        return value
    }
}
