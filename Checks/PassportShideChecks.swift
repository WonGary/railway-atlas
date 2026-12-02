import Foundation
import RailwayCore

enum PassportShideChecks {
    // Public stations, fictional service. Never open a user's account or passport.
    static func run(paths: URL) async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:scratch, withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:scratch) }
        let editions = ["2024.12.20","2025.01.01","2025.01.15","2025.02.01","2025.02.12"]
        try JSONEncoder().encode(editions).write(to:scratch.appendingPathComponent("versions.json"))
        let history = HistoricalPassengerRoutes(directory:scratch), atlas = NationalJourneyPaths(directory:paths)
        let witnesses = ["2025-12-19","2026-03-28"]
        func fixture(_ day:String, reverse:Bool=false) async throws -> (HistoricalPassengerRoutes.Evidence,LuluRoutePlan) {
            let names = reverse ? ["辛集","晋州"] : ["晋州","辛集"]
            let codes = reverse ? ["ENP","JXP"] : ["JXP","ENP"]
            for v in editions {
                let stops:[[String:Any]] = [[
                    "station_no":"1","station_name":names[0],"arrive_day_diff":0,
                    "arrive_time":"----","start_time":"08:00","mileage":0
                ],[
                    "station_no":"2","station_name":names[1],"arrive_day_diff":0,
                    "arrive_time":"08:30","start_time":"----","mileage":21
                ]]
                let row:[String:Any] = ["version":v,"trainNumber":"K9999","train_codes":"K9999","stops":stops]
                try JSONSerialization.data(withJSONObject:row).write(to:scratch.appendingPathComponent(v+"_K9999.json"),options:.atomic)
            }
            let trip = RailJourney(date:day,train:"K9999",from:names[0],to:names[1],departure:"08:00")
            guard let ev = try await history.evidence(for:trip) else {throw DataError.invalid("合成时刻缺失")}
            let plan:[String:Any] = ["providerID":"fixture","edition":witnesses[0],
                "nodes":zip(names.indices,names).map{ ["station":$0.1,"code":codes[$0.0],"kilometre":$0.0*21] as [String:Any] },
                "edges":[["lineID":1,"lineName":"石德线","aliases":["石德线"]] as [String:Any]],"stopIndices":[0,1]]
            return (ev,try JSONDecoder().decode(LuluRoutePlan.self,from:JSONSerialization.data(withJSONObject:plan)))
        }
        var count=0
        func expect(_ value:Bool,_ label:String)throws {
            guard value else {throw DataError.invalid("石德线验收："+label)}
            count+=1
        }
        let (ev,plan)=try await fixture("2025-01-15")
        func route(_ e:HistoricalPassengerRoutes.Evidence,_ p:LuluRoutePlan,_ w:[String]) async throws -> RailTrackJourney? {
            try await atlas.mappedHistoricalLeg(e,plan:p,corroboratedBy:w)
        }
        guard let forward=try await route(ev,plan,witnesses) else{throw DataError.invalid("未找到正线")}
        try forward.validate(for:ev.table)
        try expect((20700...20900).contains(forward.distance),"连续轨迹的实际长度")
        try expect(forward.source.note.contains("OpenStreetMap"),"地图来源")
        let (back,rev)=try await fixture("2025-01-15",reverse:true)
        guard let reverse=try await route(back,rev,witnesses) else{throw DataError.invalid("反向未找到正线")}
        try expect(reverse.legs[0] == Array(forward.legs[0].reversed()) ||
                   NationalJourneyPaths.stationCorridor([forward.legs[0],Array(reverse.legs[0].reversed())],
                       from:forward.legs[0][0],to:forward.legs[0].last!) != nil,"反向在同一走廊")
        for (day,allowed) in [("2024-12-31",false),("2025-01-01",true),("2025-02-01",true),("2025-02-02",false)] {
            let (dated,p) = try await fixture(day)
            try expect((try await route(dated,p,witnesses) != nil) == allowed,"图期 "+day)
        }
        try expect(try await route(ev,plan,[witnesses[0],witnesses[0]]) == nil,"重复版次")
        try expect(try await route(ev,plan,["2025-01-01","2025-02-01"]) == nil,"经由版次不在见证内")
        var different=plan;different.edges[0].lineName="测试平行线"
        try expect(try await route(ev,different,witnesses) == nil,"同站不同线")
        different=plan;different.nodes[0].code="ZZZ"
        try expect(try await route(ev,different,witnesses) == nil,"同名不同站码")
        different=plan;different.nodes[1].kilometre=20
        try expect(try await route(ev,different,witnesses) == nil,"区间里程不一致")
        print("PASS \(count) dated Shide track, direction, edition and identity checks")
    }
}
