import Foundation
import RailwayCore

/// Synthetic passengers and corridors only. The reader still checks the real public-index
/// schema and provenance. The mutated indexes are disposable fixtures, never a user's calendar.
@main enum TrackBankCheck {
    static func main() async throws {
        let stage=URL(fileURLWithPath:CommandLine.arguments[1]).standardizedFileURL
        let paths=URL(fileURLWithPath:CommandLine.arguments[2])
        let db=stage.appendingPathComponent("public-passenger-calendar.sqlite")
        guard !FileManager.default.fileExists(atPath:db.path),
              !FileManager.default.fileExists(atPath:stage.appendingPathComponent("sheets").path) else{throw DataError.invalid("需要空的测试目录")}
        func sql(_ s:String)throws {
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/sqlite3");p.arguments=[db.path,s]
            try p.run();p.waitUntilExit();guard p.terminationStatus==0 else{throw DataError.invalid("测试库建表失败")}
        }
        try sql("""
        PRAGMA application_id=1380012865; PRAGMA user_version=2;
        CREATE TABLE public_meta(commit_id,retrieved);
        INSERT INTO public_meta VALUES('d06894b12261b07c75e54274d0731b5f4bf0dd77','2026-12-01');
        CREATE TABLE fare(code,edition,calls); CREATE TABLE path_witness(code,edition,commit_id,nodes);
        """)
        let d1="2026-03-12",d2="2026-03-20"
        func fill(_ day:String,_ calls:String,_ nodes:String)throws {
            try sql("INSERT INTO fare VALUES('G99999','\(day)','\(calls)'); INSERT INTO path_witness VALUES('G99999','\(day)','abcdef1234567890','\(nodes)');")
        }
        // Fictitious train and timetable; public track between these common stations.
        let calls=#"[["赤壁北",null,480,0],["岳阳东",540,null,87]]"#
        let nodes=#"[["赤壁北",0,"京广高铁"],["岳阳东",87,""]]"#
        for day in [d1,d2] {try fill(day,calls,nodes)}
        let folder=stage.appendingPathComponent("sheets")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        func writeSheet(_ day:String)throws {
            let v=day.replacingOccurrences(of:"-",with:".")
            let stops:[[String:Any]]=[
                ["station_no":"1","station_name":"赤壁北","arrive_day_diff":0,"arrive_time":"----","start_time":"08:00","mileage":0],
                ["station_no":"2","station_name":"岳阳东","arrive_day_diff":0,"arrive_time":"09:00","start_time":"----","mileage":87]]
            let rec:[String:Any]=["version":v,"trainNumber":"G99999","train_codes":"G99999","stops":stops]
            try JSONSerialization.data(withJSONObject:rec).write(to:folder.appendingPathComponent("\(v)_G99999.json"))
        }
        try writeSheet(d1);try writeSheet(d2)
        try JSONEncoder().encode(["2026.03.12","2026.03.20"]).write(to:folder.appendingPathComponent("versions.json"))
        let reader=HistoricalPassengerRoutes(directory:folder)
        let ride=RailJourney(date:"2026-03-16",train:"G99999",from:"赤壁北",to:"岳阳东",departure:"08:00")
        guard let ev=try await reader.evidence(for:ride),
              let (p,versions)=try await reader.bracketedPlan(for:ev),versions.count==2 else{throw DataError.invalid("缺少双版证据")}
        let atlas=NationalJourneyPaths(directory:paths)
        guard let track=try await atlas.witnessedHistoricalJourney(ev,plan:p) else{throw DataError.invalid("缺少已登记的原始几何")}
        try track.validate(for:ev.table)
        var wrong=p;wrong.edges[0].lineName="平行测试线"
        guard try await atlas.witnessedHistoricalJourney(ev,plan:wrong)==nil else{throw DataError.invalid("误选平行线")}
        wrong=p;wrong.nodes[1].kilometre+=1
        guard try await atlas.witnessedHistoricalJourney(ev,plan:wrong)==nil else{throw DataError.invalid("忽略经由里程标")}
        try fill(d2,calls,nodes.replacingOccurrences(of:"京广高铁",with:"平行测试线"))
        guard try await reader.bracketedPlan(for:ev)==nil else{throw DataError.invalid("冲突版次被接受")}
        try sql("DELETE FROM path_witness WHERE nodes LIKE '%平行测试线%'; UPDATE fare SET calls=replace(calls,'480','481') WHERE edition='\(d2)'")
        guard try await reader.bracketedPlan(for:ev)==nil else{throw DataError.invalid("发时不同仍借用经由")}
        try sql("UPDATE fare SET calls=replace(calls,'481','480'); DELETE FROM path_witness WHERE edition='\(d2)'")
        guard try await reader.bracketedPlan(for:ev)==nil else{throw DataError.invalid("单版不能当作前后夹证")}
        print("PASS 7: two dated witnesses, original geometry, parallel railway, mileage mark, conflicting route, departure, one-sided calendar")
    }
}
