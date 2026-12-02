import Foundation
import RailwayCore

/// Uses the two production store types, with a new temporary passport on each run.
@main enum OwnerStoreChecks {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-owner-\(UUID())",isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = JourneyStore(directory:root)
        func require(_ ok:Bool) throws { if !ok { throw DataError.invalid("虚构票据的乘车人核对失败") } }
        func ticket(_ seat:String,_ owner:PassportPassenger) -> RailJourney {
            var r = RailJourney(date:"2025-01-18",train:"G123",from:"示例东",to:"示例南",status:.travelled,source:"12306 积分明细",note:"测试备注")
            var t = PassportTicket(); t.seatClass="二等座"; t.seat=seat; t.coach="03"; t.fare="12.5"; t.pointsProject="兑换车票"
            r.ticket=t; r.setPassenger(owner);return r
        }
        let a=ticket("017A",.mine), b=ticket("017B",.unknown)
        try require(store.save(a) && store.save(b) && store.travelled.map(\.id)==[a.id])
        let csv="乘车日期,车次,发站,到站,席别,车厢号,座位号,乘车人姓名,兑换人,积分项目\n2025-01-18,G123,示例东,示例南,二等座,03,017B,虚构甲,虚构甲,兑换车票\n2025-01-18,G123,示例东,示例南,二等座,03,017A,虚构乙,虚构甲,兑换车票"
        let evidence=PassportEvidence.extract(csv,source:.points,personalName:"虚构甲").rides
        func changes() -> [PassportEvidence.OwnerChange] {PassportEvidence.ownershipReview(book:store.journeys,evidence:evidence)}
        let first=changes()
        try require(Set(first.map(\.id))==[a.id,b.id] && first.filter(\.needsExplicitChoice).map(\.id)==[a.id])
        let before=try Data(contentsOf:store.databaseFile)
        try require(!store.saveReviewedOwners(evidence,preview:first,selected:[]) && (try Data(contentsOf:store.databaseFile))==before)
        let defaults=Set(first.filter{!$0.needsExplicitChoice}.map(\.id))
        try require(defaults==[b.id] && store.saveReviewedOwners(evidence,preview:first,selected:defaults))
        try require(Set(store.travelled.map(\.id))==[a.id,b.id])
        try require(!store.saveReviewedOwners(evidence,preview:first,selected:[a.id]))
        let next=changes()
        try require(next.map(\.id)==[a.id] && next[0].needsExplicitChoice)
        // Another window saves after this preview. The database's compare-and-swap
        // must preserve that edit even though this window still holds its old book.
        let second=JourneyStore(directory:root)
        var editedB=try second.journeys.first(where:{$0.id==b.id}) ?? {throw DataError.invalid("缺少虚构票 B")}()
        editedB.note="第二个窗口刚改的备注"
        try require(second.save(editedB))
        try require(!store.saveReviewedOwners(evidence,preview:next,selected:[a.id]))
        let refreshed=JourneyStore(directory:root)
        let latest=PassportEvidence.ownershipReview(book:refreshed.journeys,evidence:evidence)
        try require(latest.map(\.id)==[a.id] && latest[0].needsExplicitChoice)
        let masked=PassportEvidence.extract(csv.replacingOccurrences(of:"虚构乙",with:"虚*"),source:.points,personalName:"虚构甲").rides
        try require(!refreshed.saveReviewedOwners(masked,preview:latest,selected:[a.id]))
        try require(refreshed.saveReviewedOwners(evidence,preview:latest,selected:[a.id]))
        try require(PassportEvidence.ownershipReview(book:refreshed.journeys,evidence:evidence).isEmpty)
        var expectedA=a;expectedA.setPassenger(.other)
        let reopened=JourneyStore(directory:root)
        try require(RailwayPassportDatabase.sameJourneys(reopened.journeys,[expectedA,editedB]))
        try require(reopened.travelled.map(\.id)==[b.id] && reopened.visitedStations==2)
        let json=try String(contentsOf:reopened.file,encoding:.utf8)
        let db=try Data(contentsOf:reopened.databaseFile)
        for name in ["虚构甲","虚构乙"] {
            try require(!json.contains(name) && db.range(of:Data(name.utf8))==nil)
        }
        print("PASS：同笔两人、颠倒票序、冲突默认不选、取消、只补待核、过期预览、跨窗口修改、打码、手动更正、本人足迹、SQLite 重开、姓名未写入数据库或 JSON。")
    }
}
