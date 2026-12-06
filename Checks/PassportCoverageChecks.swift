import Foundation
import RailwayCore

enum PassportCoverageChecks {
    static func run() throws {
        typealias C = PassportRouteCoverage
        let a=Coordinate(31,118), b=Coordinate(31.001,118), c=Coordinate(31.002,118)
        let d=Coordinate(31.005,118), e=Coordinate(31.006,118)
        var n=0
        func check(_ ok:Bool)throws { guard ok else{throw DataError.invalid("分段连续性测试第 \(n+1) 项失败")};n+=1 }
        func line(_ p:Coordinate,_ q:Coordinate)->C.Match { .verified([p,q],source:"测试轨迹") }
        let separated=try C(stops:["甲","乙","丙","丁","戊"],intervals:[line(a,b),.unresolved("线路不唯一"),line(c,d),line(d,e)])
        try check(separated.total==4 && separated.matched==3)
        try check(separated.gaps.map(\.id)==[1] && separated.gaps[0].reason=="线路不唯一")
        try check(separated.runs.map(\.id)==[0,2] && separated.runs.map(\.count)==[1,2])
        try check(separated.runs.last?.from=="丙" && separated.runs.last?.to=="戊" && separated.brokenJoins.isEmpty)
        let broken=try C(stops:["甲","乙","丙"],intervals:[line(a,b),line(d,e)])
        try check(broken.runs.count==2 && broken.brokenJoins==["乙"] && broken.gaps.isEmpty)
        let close=try C(stops:["甲","乙","丙"],intervals:[line(a,b),line(c,d)])
        try check(close.runs.count==1 && close.matched==2 && close.brokenJoins.isEmpty)
        for bad in [line(a,a), line(a,Coordinate(91,118)), line(a,Coordinate(31.02,118)),
                    C.Match.verified([a],source:"无后点"), .verified([a,b],source:"")] {
            let result=try C(stops:["甲","乙","丙"],intervals:[bad,line(d,e)])
            try check(result.gaps.map(\.id)==[0] && result.runs.map(\.id)==[1])
        }
        try check((try? C(stops:["甲","乙"],intervals:[]))==nil)
        try check((try? C(stops:["甲",""],intervals:[line(a,b)]))==nil)
        let all=try C(stops:["甲","乙","丙"],intervals:[.unresolved("缺轨迹"),.unresolved("经由冲突")])
        try check(all.runs.isEmpty && all.gaps.count==all.total && all.matched==0)
        // 自动补全的区段不算核实，但能和核实区段拼成全程；站内相距超过 1.5 km 时不拼。
        func guess(_ p:Coordinate,_ q:Coordinate)->C.Match { .inferred([p,q],source:"测试候选",manual:false,choice:"x",kilometres:1) }
        let mixed=try C(stops:["甲","乙","丙","丁"],intervals:[line(a,b),guess(b,c),line(c,d)])
        try check(mixed.matched==2 && mixed.inferred.map(\.id)==[1] && mixed.gaps.isEmpty && mixed.assembledLegs?.count==3)
        try check(mixed.runs.map(\.id)==[0,2] && mixed.brokenJoins.isEmpty)
        let far=try C(stops:["甲","乙","丙"],intervals:[line(a,b),guess(Coordinate(31.03,118),Coordinate(31.04,118))])
        try check(far.inferred.count==1 && far.assembledLegs==nil)
        try check(separated.assembledLegs==nil && close.assembledLegs?.count==2)
        let empty=try C(stops:["甲","乙"],intervals:[.inferred([a,b],source:"",manual:false,choice:"x",kilometres:1)])
        try check(empty.gaps.map(\.id)==[0] && empty.inferred.isEmpty)
        print("PASS \(n) partial-route interval and station-join checks")
        try checkStationOverlap()
    }

    /// 自动补全按车型挑走廊：北京西—石家庄同时有京广高铁和京广线，用中间站的位置判断，不靠长度。
    static func autoMatch() async throws {
        let paths=NationalJourneyPaths()
        let options=try await paths.passportCandidates(from:"北京西",to:"石家庄",kilometres:281)
        guard let fast=NationalJourneyPaths.preferredCandidate(options,train:"G71"),
              let slow=NationalJourneyPaths.preferredCandidate(options,train:"Z1"),fast.id != slow.id,
              let east=await paths.stationPin("保定东"),let old=await paths.stationPin("保定") else {
            throw DataError.invalid("北京西—石家庄应有高速和普速两条候选走廊（实得 \(options.count) 条）")
        }
        func gap(_ line:[Coordinate],_ p:Coordinate)->Double { line.map { RailTrackJourney.metres($0,p) }.min() ?? .infinity }
        guard gap(fast.points,east)<800, gap(fast.points,old)>3000, gap(slow.points,old)<800, gap(slow.points,east)>3000 else {
            throw DataError.invalid("自动补全没有按车型选对走廊")
        }
        guard fast.mainFamilies & 1 != 0, slow.mainFamilies & 4 != 0,
              try await paths.passportCandidates(from:"北京西",to:"石家庄",kilometres:500).isEmpty,
              try await paths.passportCandidates(from:"北京西",to:"北京西",kilometres:10).isEmpty else {
            throw DataError.invalid("自动补全候选的车型或里程过滤不符")
        }
        // 郑州东—武汉按京广线运价里程 538 km 计价，高铁轨道只有约 472 km：要放宽到 18% 才找得到。
        let wide=try await paths.passportCandidates(from:"郑州东",to:"武汉",kilometres:538)
        guard let hsr=NationalJourneyPaths.preferredCandidate(wide,train:"G79"), hsr.deviation>0.08, hsr.deviation<=0.18,
              hsr.counts[0]>0 else { throw DataError.invalid("郑州东—武汉没有按高铁走廊补全") }
        // 计价里程贴近普速线、高铁轨道短一成多时：按偏差分档的旧规则会让 G 车取普速走廊（只要有一趟 G 走过），
        // 按次数加权后取高铁。普速车仍取普速走廊。
        typealias Option = NationalJourneyPaths.MapAlternative
        let line = [Coordinate(34,113),Coordinate(34.01,113)]
        let conventional = Option(id:"conventional", points:line, kilometres:537, counts:SIMD3(8,35,31), deviation:0.002)
        let highSpeed = Option(id:"high-speed", points:line, kilometres:472, counts:SIMD3(316,35,23), deviation:0.12)
        let conflict = Option(id:"out-of-plan",points:line,kilometres:500,fitsPlan:false)
        guard NationalJourneyPaths.assignedCandidate([highSpeed,conventional],saved:"",allowUnique:true)==nil,
              NationalJourneyPaths.assignedCandidate([highSpeed,conventional],saved:"conventional",allowUnique:true)?.id=="conventional",
              NationalJourneyPaths.assignedCandidate([highSpeed],saved:"",allowUnique:true)?.id=="high-speed",
              NationalJourneyPaths.assignedCandidate([highSpeed],saved:"",allowUnique:false)==nil,
              NationalJourneyPaths.assignedCandidate([highSpeed],saved:"old-id",allowUnique:true)==nil,
              NationalJourneyPaths.assignedCandidate([conflict],saved:"out-of-plan",allowUnique:true)==nil else {
            throw DataError.invalid("参考径路的选择、同期经由或里程边界不符")
        }
        guard NationalJourneyPaths.preferredCandidate([conventional,highSpeed],train:"G79")?.id=="high-speed",
              NationalJourneyPaths.preferredCandidate([conventional,highSpeed],train:"K1")?.id=="conventional",
              NationalJourneyPaths.preferredCandidate([conventional,highSpeed],train:"D2")?.id=="conventional",
              NationalJourneyPaths.preferredCandidate([Option(id:"x",points:line,kilometres:1)],train:"G1")?.id=="x",
              // 北京西—石家庄：两条走廊的动车次数相同、长度都贴近计价里程时，动车取高速车多的那条。
              NationalJourneyPaths.preferredCandidate([Option(id:"old", points:line, kilometres:281, counts:SIMD3(8,35,31)),
                                                       Option(id:"new", points:line, kilometres:280, counts:SIMD3(316,35,23), deviation:0.004)],
                                                      train:"D901")?.id=="new",
              NationalJourneyPaths.preferredCandidate([],train:"G1")==nil else {
            throw DataError.invalid("自动补全按车次数加权挑走廊不符")
        }
        print("PASS 自动补全：北京西—石家庄 \(options.count) 条候选，G 走保定东、Z 走保定；郑州东—武汉按运价里程放宽后取高铁；按次数加权挑走廊；里程不符的不收")
    }
    private static func checkStationOverlap() throws {
        func p(_ x:Double,_ y:Double=0)->Coordinate { .init(37+y/111195,115+x/(111195*cos(37 * .pi/180))) }
        let incoming=[p(-800),p(-300),p(0),p(80),p(140)], outgoing=[p(0,2),p(85,2),p(180,3),p(520,3)]
        func cut(_ first:[Coordinate],_ next:[Coordinate],pin:Coordinate = p(0))->[Coordinate]? {
            PassportStationJoin.trimmedArrival(first,departing:next,station:pin)
        }
        var n=0
        func check(_ test:Bool)throws{guard test else{throw DataError.invalid("站内轨迹重叠核验第 \(n+1) 项失败")};n+=1}
        let ok=cut(incoming,outgoing)
        try check(ok == Array(incoming.prefix(3)))
        try check(abs(RailTrackJourney.length(incoming)-RailTrackJourney.length(ok ?? [])-140)<1)
        let reverse=cut(Array(outgoing.reversed()),Array(incoming.reversed()))
        try check(reverse != nil && RailTrackJourney.metres(reverse!.last!,incoming.last!)<4)
        try check(cut([p(-800),p(-31),p(141)],outgoing)?.count==3) // interior of a source edge
        try check(cut(incoming,[p(0,20),p(140,20),p(520,20)])==nil)
        try check(cut(incoming,[p(0),p(0,160),p(-200,160)])==nil)
        try check(cut(incoming,[p(0),p(-140),p(-520)])==nil)
        try check(cut(incoming,[p(0),p(70,21),p(140),p(520)])==nil)
        try check(cut(incoming,[p(0),p(140),p(100),p(140),p(520)])==nil)
        try check(cut([p(-800),p(0),p(70),p(0),p(140)],outgoing)==nil)
        try check(cut(incoming,outgoing,pin:p(900))==nil)
        try check(cut(incoming,[p(140),p(520)])==nil)
        try check(cut([p(-800),p(0),p(280)],outgoing)==nil)
        try check(cut([p(0),p(140)],outgoing)==nil)
        try check(cut([p(-4000),p(140)],outgoing)==nil)
        try check(cut(incoming,[])==nil && cut([],outgoing)==nil)
        try check(cut(incoming,[p(0),.init(.nan,0)])==nil)
        // A transverse stub at the end of an arrival (郑州东 case) is not a duplicate rail.
        try check(cut([p(-800),p(-300),p(0),p(0,178)],[p(0),p(400)])==nil)
        print("PASS \(n) same-direction overlap, reverse, crossing and gap checks")
        n=0
        let joint=Coordinate(34.75985,113.77203), stub=Coordinate(34.75998,113.77397)
        let approach=Coordinate(34.77406333333333,113.77109333333334), departure=Coordinate(34.748335,113.77299500000001)
        let zpin=Coordinate(34.760194,113.773253), a=[approach,joint,stub], b=[joint,departure]
        func z(_ aa:[Coordinate],_ bb:[Coordinate],_ station:String="郑州东",_ date:String="2026-03-15",_ edition:String="2026-11-24",_ pin:Coordinate=zpin)->[Coordinate]? {
            PassportStationJoin.mappedStationCut(aa,departing:bb,station:station,pin:pin,origin:date,atlasEdition:edition)
        }
        try check(z(a,b)==[approach,joint])
        try check(z(a,b,"郑州东","2026-03-01") != nil && z(a,b,"郑州东","2026-04-01") != nil)
        try check(z(a,b,"郑州东","2026-02-28")==nil && z(a,b,"郑州东","2026-04-02")==nil)
        try check(z(a,b,"郑州东","2026-03-00")==nil)
        try check(z(a,b,"郑州")==nil)
        try check(z(a,b,"郑州东","2026-03-15","2026-11-25")==nil)
        try check(z(a,b,"郑州东","2026-03-15","2026-11-24",p(0))==nil)
        try check(z([approach,joint,.init(stub.latitude,stub.longitude+0.00001)],b)==nil)
        try check(z(a,[.init(joint.latitude+0.00001,joint.longitude),departure])==nil)
        try check(z([departure,joint,stub],b)==nil && z(a,[joint,approach])==nil)
        try check(z([.init(34.7602,113.7740),joint,stub],b)==nil)
        try check(z([joint,stub],b)==nil && z(a,[joint])==nil)
        print("PASS \(n) dated Zhengzhoudong station geometry checks")
    }
}
