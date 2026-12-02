import Foundation
import RailwayCore

/// Public train data and synthetic tickets. Mutations are allowed only on a disposable fixture.
@main enum DatedKeyChecks {
    static func main() async throws {
        let args=CommandLine.arguments
        guard args.count==3 else{throw DataError.invalid("需要临时测试库和历史时刻目录")}
        let file=URL(fileURLWithPath:args[1]).resolvingSymlinksInPath(),folder=URL(fileURLWithPath:args[2])
        let temp=URL(fileURLWithPath:"/private/tmp",isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
        guard file.standardizedFileURL.path.hasPrefix(temp.path+"/"),file.lastPathComponent=="test.sqlite",
              (try file.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile==true else{throw DataError.invalid("只在临时测试库运行")}
        let reader=HistoricalPassengerRoutes(directory:folder)
        var count=0
        func check(_ ok:Bool,_ name:String)throws {guard ok else{throw DataError.invalid(name)};count+=1}
        func rows(_ sql:String)throws {
            let task=Process();task.executableURL=URL(fileURLWithPath:"/usr/bin/sqlite3");task.arguments=[file.path,sql]
            try task.run();task.waitUntilExit();guard task.terminationStatus==0 else{throw DataError.invalid("测试库写入失败")}
        }
        let ride=RailJourney(date:"2026-01-12",train:"G81",from:"北京西",to:"深圳北",departure:"14:00")
        guard let h=try await reader.evidence(for:ride) else{throw DataError.invalid("缺失本测试的公开历史时刻")}
        func proof(_ j:RailJourney)throws->DatedServiceKey? {try DatedServiceKey.match(at:file,ride:j,history:h)}
        let base=try proof(ride)
        try check(base?.id=="2400000G8124" && base?.kilometres.last==2400,"完整编号与路路通里程")
        try check(base?.origin=="2026-01-12" && (base?.witnesses.count ?? 0)>2,"前后独立版次")
        var bad=ride;bad.departure="14:01";try check(try proof(bad)==nil,"发时不同")
        bad=ride;bad.date="2026-01-13";try check(try proof(bad)==nil,"旧历史时刻不能为另一日作证")
        bad=ride;bad.from=ride.to;bad.to=ride.from;try check(try proof(bad)==nil,"上下车方向")
        try rows("INSERT INTO run SELECT code,base,days,explicit,profile,'2400000G819X' FROM run WHERE service_key='2400000G8124'")
        try check(try proof(ride)==nil,"同号同日同时刻而完整编号不同")
        try rows("DELETE FROM run WHERE service_key='2400000G819X';")
        try rows("UPDATE witness SET via='!' WHERE code='G81' AND edition='2026-01-23' AND via!='';")
        try check(try proof(ride)==nil,"互相矛盾的经由")
        try rows("UPDATE witness SET via='\(base!.via)' WHERE code='G81' AND via='!';")
        try rows("UPDATE witness SET nondaily=1 WHERE code='G81'; UPDATE run SET explicit=0 WHERE code='G81';")
        try check(try proof(ride)==nil,"非每日列车缺乏开行依据")
        try rows("UPDATE run SET explicit=1 WHERE code='G81'; UPDATE witness SET nondaily=0 WHERE code='G81';")
        try rows("INSERT INTO marks VALUES(-1,'[0,999]'); INSERT INTO witness SELECT code,edition,commit_id,profile,-1,via,nondaily FROM witness WHERE code='G81' AND edition='2026-01-13';")
        try check(try proof(ride)==nil,"冲突或不完整的区间里程")
        try rows("DELETE FROM witness WHERE marks=-1; DELETE FROM witness WHERE code='G81' AND edition<='2026-01-12';")
        try check(try proof(ride)==nil,"只有乘车日之后的版次")
        print("PASS \(count) dated service key checks")
    }
}
