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
        print("PASS \(n) partial-route interval and station-join checks")
        try checkStationOverlap()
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
