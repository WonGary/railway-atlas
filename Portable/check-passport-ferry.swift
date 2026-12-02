import Foundation

// Compile as an internal RailwayCore fixture. None of the values are taken from a passport.
@main enum FerryChecks {
    static func main() throws {
        let file=URL(fileURLWithPath:CommandLine.arguments[1])
        guard let bank=try PassportRailFerry.read(file) else{throw DataError.invalid("缺少轮渡测试数据")}
        typealias Evidence = HistoricalPassengerRoutes.Evidence
        func leg(_ train:String="Z504", _ origin:String="2026-03-20", _ day:String="2026-03-22",
                 _ from:String="湛江西", _ to:String="海口", _ dep:Int=2, _ arr:Int=415,
                 _ aliases:Set<String>=["Z501","Z504"], _ fares:[Int]=[0,308]) -> Evidence {
            let t=RailTimetable(id:"public-test",train:train,serviceDate:day,source:.init(title:"公开排图",url:"https://www.openstreetmap.org/way/25172513",retrievedOn:"2026-03-28"),
                                stops:[.init(from,arrival:nil,departure:dep),.init(to,arrival:arr,departure:nil)])
            return Evidence(table:t,kilometres:fares,editions:["2026.03.20","2026.04.10"],trainNumbers:aliases,originDay:origin)
        }
        var count=0
        func check(_ ok:Bool,_ msg:String)throws {guard ok else{throw DataError.invalid(msg)};count+=1}
        let yes=bank.match(leg())
        try check(yes?.count==160 && ((yes.map{RailTrackJourney.length($0)} ?? 0)/1000)>150,"正向含海段")
        try check(bank.match(leg("Z501","2026-03-28","2026-03-30"))==yes,"另一有效始发日和同一列车的另一个车次")
        try check(bank.match(leg("Z504","2026-03-19","2026-03-21"))==nil,"不能跨出起始图期")
        try check(bank.match(leg("Z504","2026-03-29","2026-03-31"))==nil,"不能跨出截止图期")
        try check(bank.match(leg("Z504","2026-03-20","2026-03-21"))==nil,"跨午夜的上车日")
        try check(bank.match(leg("Z111"))==nil,"不能按其他车次借线")
        try check(bank.match(leg("Z504","2026-03-20","2026-03-22","海口","湛江西"))==nil,"反向未核实")
        try check(bank.match(leg("Z504","2026-03-20","2026-03-22","湛江西","海口",3))==nil,"始发分不符")
        try check(bank.match(leg("Z504","2026-03-20","2026-03-22","湛江西","海口",2,416))==nil,"到达分不符")
        try check(bank.match(leg("Z504","2026-03-20","2026-03-22","湛江西","海口",2,415,["Z504"]))==nil,"单一别名不足")
        var change=leg();change.corridorDistance=true;try check(bank.match(change)==nil,"不能把经由参考里程误作客票证据")
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("rail-ferry-"+UUID().uuidString+".json")
        try Data("{}".utf8).write(to:tmp,options:.withoutOverwriting)
        defer{try? FileManager.default.removeItem(at:tmp)}
        do { _=try PassportRailFerry.read(tmp);throw CocoaError(.fileReadCorruptFile) }
        catch is DataError {count+=1}
        print("PASS \(count) rail-ferry scope, date, geometry and fingerprint checks")
    }
}
