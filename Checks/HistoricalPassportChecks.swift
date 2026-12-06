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
        func sheet(_ version:String,_ calls:[(String,Int)],dep:String = "08:00",diff:Int = 0,codes:String="G123")throws {
            let stops=calls.enumerated().map { i, item -> [String:Any] in
                ["station_no":String(i+1),"station_name":item.0,"arrive_day_diff":i == 0 ? 0:diff,
                 "arrive_time":i==0 ? "----" : "10:\(String(format:"%02d",i*2))",
                 "start_time":i==0 ? dep : (i==calls.count-1 ? "----":"10:\(String(format:"%02d",i*2+1))"),
                 "mileage":item.1]
            }
            let object:[String:Any]=["version":version,"trainNumber":"G123","train_codes":codes,"stops":stops]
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
        night.date="2025-03-15"
        try require(try await actor.evidence(for:night)?.editions == [v1,v2],"换版当天上车按前夜始发日")
        let far="2025.11.15"
        try sheet(far,[("始发",0),("甲",40),("丙",100)],dep:"22:00",diff:1)
        try JSONEncoder().encode([v1,far]).write(to:dir.appendingPathComponent("versions.json"))
        try require(try await HistoricalPassengerRoutes(directory:dir).evidence(for:night)?.referenceOnly == false,"票面与前后两版各站时刻和里程一致")
        var undatedClock=night; undatedClock.departure=""
        try require(try await HistoricalPassengerRoutes(directory:dir).evidence(for:undatedClock)?.referenceOnly == true,"间隔较大的版次缺票面发时时只供核对")
        try JSONEncoder().encode([v1,v2]).write(to:dir.appendingPathComponent("versions.json"))
        night.date="2025-02-27"
        try require(try await actor.evidence(for:night)==nil,"首份快照之前不得倒推")
        try sheet(v1,earlier,codes:"G123/G126");try sheet(v2,earlier,codes:"G126/G123")
        guard let alias=try await actor.evidence(for:j) else {throw DataError.invalid("同车次号缺失")}
        try require(alias.trainNumbers==["G123","G126"] && alias.table.train==j.train,"共同车次号只用于查询，不改票面车次")
        let leg=try alias.adjacentLeg(at:1)
        try require(leg.kilometres==[0,50] && leg.table.stops.map(\.station)==["乙","丙"] && leg.trainNumbers==alias.trainNumbers,"区间里程归零")
        try sheet(v2,earlier,codes:"G123/G128")
        try require(try await actor.evidence(for:j)?.trainNumbers==["G123"],"不借用仅一版出现的车次号")
        let sheetsRoot=dir.appendingPathComponent("sheets"), sheetFile=dir.appendingPathComponent("upload.json")
        let imported=HistoricalPassengerRoutes(directory:sheetsRoot.appendingPathComponent("HistoricalQueries"))
        func archive(_ kind:String,_ days:[String])throws {
            let calls:[[Any]]=[["甲",NSNull(),1435],["乙",1443,1445],["丙",1455,NSNull()]]
            let entry:[String:Any]=["kind":kind,"codes":["Z123"],"days":days,"edition":"2023-12-15",
                "source":"https://github.com/example/trains/blob/0123456789012345678901234567890123456789/sample.csv","calls":calls]
            try JSONSerialization.data(withJSONObject:["version":1,"sheets":[entry]]).write(to:sheetFile)
        }
        let refRide=RailJourney(date:"2023-12-14",train:"Z123",from:"乙",to:"丙",departure:"00:05")
        try archive("reference",[]);try require(try await imported.importArchiveSheets(sheetFile)==1,"导入快照")
        try require(try await imported.importArchiveSheets(sheetFile)==0,"同一资料幂等")
        try require(try await imported.evidence(for:refRide)?.referenceOnly==true,"单一快照只能参考")
        var otherTime=refRide;otherTime.departure="00:06"
        try require(try await imported.evidence(for:otherTime)==nil,"参考版次需匹配票面发时")
        try archive("exact",["2023-12-13"]);_ = try await imported.importArchiveSheets(sheetFile)
        try require(try await imported.evidence(for:refRide)?.referenceOnly==false,"按前夜的始发日期核对")
        var priorYear=refRide;priorYear.date="2022-12-14"
        try require(try await imported.evidence(for:priorYear)==nil,"不拿跨年的旧版次填行程")
        func dict(_ names:[String],_ ids:[Int],spare:Bool=false)throws -> LuluRouteDatabase {
            var lines=[[String:Any]](),routes=[[String:Any]]()
            for (i,id) in ids.enumerated() {
                let stations=names.enumerated().map { j,n in
                    ["name":(i==1 && n=="乙" ? "丁":n),"code":"TT","kilometre":j*50] as [String:Any]
                }
                lines.append(["id":id,"name":i==1 ? "另一线":"京甲线","stations":stations])
                routes.append(["id":String(format:"00000G%04d01",100+i),"end":spare ? names[0] : names.last!,
                               "parts":[["from":spare ? names.last!:names[0],"lineID":id]]])
            }
            let json=try JSONSerialization.data(withJSONObject:["lines":lines,"routes":routes])
            let db=try JSONDecoder().decode(LuluRouteDatabase.self,from:json);try db.validate();return db
        }
        let st=["甲","乙","丙"]
        let x=try dict(st,[11]).corridorLookup(), y=try dict(st,[27]).corridorLookup()
        let z=try dict(st,[11,39]).corridorLookup()
        guard let p=try x.plan(from:"甲",to:"丙",kilometres:100,edition:"2025-03-01"),
              let p2=try y.plan(from:"甲",to:"丙",kilometres:100,edition:"2025-03-15") else {throw DataError.invalid("应有共同经由")}
        try require(p.sameAlignment(as:p2),"线路换号不改变实际走向")
        try require(try x.plan(from:"丙",to:"甲",kilometres:100,edition:"2025-03-01")==nil,"不能倒转无此方向的经由")
        try require(try x.plan(from:"甲",to:"丙",kilometres:103,edition:"2025-03-01")==nil,"相对计价里程不符")
        let competing=Result{try z.plan(from:"甲",to:"丙",kilometres:100,edition:"2025-03-01")}
        if case .success=competing {throw DataError.invalid("两条里程相同的平行线不能二选一")}
        let dup=try dict(["甲","乙","甲","丙"],[11]).corridorLookup()
        let repeated=Result{try dup.plan(from:"甲",to:"丙",kilometres:50,edition:"2025-03-01")}
        if case .success(.some)=repeated {throw DataError.invalid("不能擅自选择重复站的一次出现")}
        let renamed=try dict(st,[77],spare:true).corridorLookup()
        try require(try renamed.plan(from:"丙",to:"甲",kilometres:100,edition:"2025-03-15")?.nodes.map(\.station)==st.reversed(),"按实际反向经由读取")
        let base=(0...100).map{Coordinate(30,110+Double($0)*0.001)}
        let a=base[0],b=base.last!
        let siding=base.enumerated().map {i,p in Coordinate(p.latitude+max(0,0.002-Double(i)*0.0004),p.longitude)}
        try require(NationalJourneyPaths.stationCorridor([base,siding],from:a,to:b)==base,"保留有记录的站内接入线")
        var parallel=base;for i in 30...70 {parallel[i].latitude+=0.003}
        try require(NationalJourneyPaths.stationCorridor([base,parallel],from:a,to:b)==nil,"站外平行线不可视为同线")
        let loop=Array(base[...30])+Array(base[0...30].reversed())+Array(base.dropFirst())
        try require(NationalJourneyPaths.stationCorridor([base,loop],from:a,to:b)==nil,"离站后折返不得裁掉")
        try require(NationalJourneyPaths.stationCorridor([base,Array(base.reversed())],from:a,to:b)==nil,"站区相同不能扭转方向")
        print("PASS 20 historical timetable, track and ambiguity checks")
        try renamedPassThrough()
        try mappedWest()
    }

    private static func mappedWest() throws {
        func plan(_ edition:String,old:Bool,reverse:Bool=false)throws -> LuluRoutePlan {
            typealias Row=(String,String,Int,String)
            let west:[Row]=old ? [("北京西","BXP",0,"西长线"),("长阳村所","CYI",27,"京广线")] :
                [("北京西","BXP",0,"西长铁路"),("衙门口东","YMI",9,"西长铁路"),("后吕村","HIP",19,"西长铁路"),("房山东","CYI",28,"西长铁路")]
            let rows=west+[("良乡","LAP",31,"京广线"),("涿州","ZXP",64,"京广线"),("高碑店","GBP",84,"京广线"),("徐水","XSP",122,"京广线"),("保定","BDP",146,"")]
            let indices=reverse ? Array(rows.indices.reversed()):Array(rows.indices)
            let nodes:[[String:Any]]=indices.map{i in ["station":rows[i].0,"code":rows[i].1,"kilometre":reverse ? 146-rows[i].2:rows[i].2]}
            let edges:[[String:Any]]=indices.dropLast().map{i in ["lineID":1,"lineName":rows[reverse ? i-1:i].3,"aliases":[rows[reverse ? i-1:i].3]]}
            let obj:[String:Any]=["edition":edition,"providerID":"test","nodes":nodes,"edges":edges,"stopIndices":[0,rows.count-1]]
            return try JSONDecoder().decode(LuluRoutePlan.self,from:JSONSerialization.data(withJSONObject:obj))
        }
        let a=try plan("2025-12-19",old:true),b=try plan("2026-11-20",old:false)
        let ar=try plan("2026-03-28",old:true,reverse:true),br=try plan("2026-11-20",old:false,reverse:true)
        var count=0
        func check(_ ok:Bool)throws {guard ok else{throw DataError.invalid("西长线范围核对第 \(count+1) 项失败")};count+=1}
        func pick(_ plans:[LuluRoutePlan],_ date:String="2025-02-01")->LuluRoutePlan? {LuluRoutePlan.mappedWestAlignment(plans,date:date)}
        try check(pick([a,b])==b);try check(pick([br,ar])==br);try check(pick([b])==nil)
        try check(pick([a,br])==nil);try check(pick([a,b],"2024-10-31")==nil);try check(pick([a,b],"2026-11-02")==nil)
        var z=b;z.edges[5].lineName="京广高铁";try check(pick([a,b,z])==nil)
        z=b;z.nodes[3].code="ZZZ";try check(pick([a,z])==nil)
        z=b;z.nodes[2].kilometre+=1;try check(pick([a,z])==nil)
        z=b;z.edition="2026-11-21";try check(pick([a,z])==nil)
        z=b;z.stopIndices=[0,4,8];try check(pick([a,z])==nil)
        print("PASS \(count) mapped corridor scope, alignment, edition and date checks")
    }

    private static func renamedPassThrough() throws {
        typealias DB=LuluRouteDatabase
        func make(_ name:String,_ edition:String,_ forwards:Bool=true)throws -> LuluRoutePlan {
            let rows=[["双桥","SQP",12],[name,"TOP",20],["高辛庄所","12P",28]]
            let stations=rows.map {["name":$0[0],"code":$0[1],"kilometre":$0[2]]}
            let start=forwards ? "双桥":"高辛庄所",end=forwards ? "高辛庄所":"双桥"
            let object:[String:Any]=["lines":[["id":1,"name":"京哈线","stations":stations]],
                                      "routes":[["id":"00000G010001","end":end,"parts":[["from":start,"lineID":1]]]]]
            let db=try JSONDecoder().decode(DB.self,from:JSONSerialization.data(withJSONObject:object))
            guard let p=try db.corridorLookup().plan(from:start,to:end,kilometres:16,edition:edition) else {throw DataError.invalid("缺少更名测试径路")}
            return p
        }
        let old=try make("通州","2025-12-19"),new=try make("中仓","2026-03-28")
        let rev=try make("中仓","2026-03-28",false),oldRev=try make("通州","2025-12-19",false)
        var count=0
        func check(_ value:Bool,_ msg:String)throws {
            guard value else {throw DataError.invalid("中间站更名：\(msg)")};count+=1
        }
        try check(old.sameAlignment(as:new) && new.sameAlignment(as:old),"更名前后双向比较")
        try check(oldRev.sameAlignment(as:rev),"两份同向的回程经由")
        try check(!old.sameAlignment(as:rev),"不倒置行车方向")
        var a=new;a.nodes[1].code="OTH";try check(!old.sameAlignment(as:a),"异码")
        a=new;a.nodes[1].station="北京通州";try check(!old.sameAlignment(as:a),"新枢纽")
        a=new;a.edges[1].lineName="京唐线";try check(!old.sameAlignment(as:a),"异线")
        a=new;a.nodes[1].kilometre+=1;try check(!old.sameAlignment(as:a),"相对里程有变")
        a=new;a.edition="2025-12-19";try check(!old.sameAlignment(as:a),"同版内不可互证")
        a=new;var b=old;a.stopIndices=[0,1,2];b.stopIndices=a.stopIndices
        try check(!b.sameAlignment(as:a),"当日旅客停站要保留原名")
        a=new;b=old;a.nodes[0].station="其他站";b.nodes[0]=a.nodes[0]
        try check(!b.sameAlignment(as:a),"相同的其他邻站也不行")
        a=new;b=old;a.nodes[2].kilometre+=1;b.nodes[2]=a.nodes[2]
        try check(!b.sameAlignment(as:a),"两版都不是已查证的八公里站间")
        print("PASS \(count) dated station rename and direction checks")
    }
}
