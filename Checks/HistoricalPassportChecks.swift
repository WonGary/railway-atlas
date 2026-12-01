import Foundation
import RailwayCore

enum HistoricalPassportChecks {
    static func run() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let v1="2025.03.01", v2="2025.03.15"
        try JSONEncoder().encode([v1,v2]).write(to:dir.appendingPathComponent("versions.json"))
        let actor = HistoricalPassengerRoutes(directory:dir)
        func sheet(_ version:String,_ calls:[(String,Int)],dep:String = "08:00",diff:Int = 0)throws {
            let stops=calls.enumerated().map { i, item -> [String:Any] in
                ["station_no":String(i+1),"station_name":item.0,"arrive_day_diff":i == 0 ? 0:diff,
                 "arrive_time":i==0 ? "----" : "10:\(String(format:"%02d",i*2))",
                 "start_time":i==0 ? dep : (i==calls.count-1 ? "----":"10:\(String(format:"%02d",i*2+1))"),
                 "mileage":item.1]
            }
            let object:[String:Any]=["version":version,"trainNumber":"G123","train_codes":"G123","stops":stops]
            try JSONSerialization.data(withJSONObject:object).write(to:dir.appendingPathComponent(version+"_G123.json"),options:.atomic)
        }
        func require(_ pass:Bool,_ label:String)throws { if !pass { throw DataError.invalid("历史径路验收：\(label)") } }
        let earlier=[("甲",0),("乙",50),("丙",100)],added=[("甲",0),("丁",25),("乙",50),("丙",100)]
        let j=RailJourney(date:"2025-03-10",train:"G123",from:"甲",to:"丙",departure:"08:00")
        try sheet(v1,earlier);try sheet(v2,added,dep:"08:05")
        let subset=try await actor.evidence(for:j)
        try require(subset?.table.stops.map(\.station)==["甲","乙","丙"] && subset?.kilometres==[0,50,100],"新增停站不冒充已知历史停站")
        var conflict=j;conflict.departure="08:05"
        try require(try await actor.evidence(for:conflict)==nil,"后版时间不能代替票面时间")
        try sheet(v2,[("甲",0),("乙",61),("丙",100)])
        try require(try await actor.evidence(for:j)==nil,"中间里程变动")
        try sheet(v2,[("甲",0),("丙",100)])
        try require(try await actor.evidence(for:j)==nil,"仅始末站相同不足以判断变更经由")
        try sheet(v2,[("甲",0),("乙",50),("丙",110)])
        try require(try await actor.evidence(for:j)==nil,"总里程冲突")
        try sheet(v1,[("始发",0),("甲",40),("丙",100)],dep:"22:00",diff:1)
        try sheet(v2,[("始发",0),("甲",40),("丙",100)],dep:"22:00",diff:1)
        var night=j; night.date="2025-03-11";night.departure="10:03"
        let over=try await actor.evidence(for:night)
        try require(over?.table.serviceDate==night.date && over?.kilometres==[0,60],"跨午夜按上车日切片")
        night.date="2025-02-27"
        try require(try await actor.evidence(for:night)==nil,"首份快照之前不得倒推")
        print("PASS 7 historical timetable and ambiguity checks")
    }
}
