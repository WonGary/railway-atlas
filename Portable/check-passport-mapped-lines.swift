import Foundation

// Compile alongside the package's RailwayCore sources (same module) with -Onone.
// No ticket rows: all plans below are fixtures derived from public line data.
@main enum MappedLineCheck {
    static func main() throws {
        let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        guard PassportCorridorTrack.hash(data)==PassportMappedLines.fingerprint else{throw DataError.invalid("not the release fixture")}
        let bank=try JSONDecoder().decode(PassportMappedLines.self,from:data)
        let full=bank.pieces
        var nodes=[LuluRoutePlan.Node](),edges=[LuluRoutePlan.Edge]()
        var offset=0
        for piece in full {
            for (i,n) in piece.nodes.enumerated() {
                if i==0 && !nodes.isEmpty {guard nodes.last?.station==n.name else{throw DataError.invalid("地图站序")};continue}
                nodes.append(.init(station:n.name,code:n.code,kilometre:offset+n.km))
                if i>0 {edges.append(.init(lineID:1,lineName:piece.line,aliases:[piece.line]))}
            }
            offset=nodes.last!.kilometre
        }
        let plan=LuluRoutePlan(providerID:"synthetic",edition:"2026-03-28",nodes:nodes,edges:edges,stopIndices:[0,nodes.count-1])
        var n=0
        func check(_ ok:Bool,_ label:String)throws {guard ok else{throw DataError.invalid(label)};n+=1}
        func matches(_ p:LuluRoutePlan,_ day:String)->Bool {bank.alternatives(p,origin:day)?.isEmpty==false}
        try check(matches(plan,"2026-03-28") && matches(plan,"2026-05-01"),"两个端点日期")
        try check(!matches(plan,"2026-03-27") && !matches(plan,"2026-05-02"),"不可用在图期外")
        var bad=plan;bad.edges[1].lineName="普速测试线";try check(!matches(bad,"2026-04-01"),"同站不同线")
        bad=plan;bad.nodes[1].code="XYZ";try check(!matches(bad,"2026-04-01"),"站所编码不符")
        bad=plan;bad.nodes[1].kilometre+=1;try check(!matches(bad,"2026-04-01"),"中间里程标不符")
        bad=plan;bad.nodes[1].station="另一路所";try check(!matches(bad,"2026-04-01"),"不能跨过未知站所")
        var back=plan;back.nodes=plan.nodes.reversed().map{.init(station:$0.station,code:$0.code,kilometre:offset-$0.kilometre)}
        back.edges.reverse()
        let forward=bank.alternatives(plan,origin:"2026-04-01")!,reverse=bank.alternatives(back,origin:"2026-04-01")!
        try check(forward.allSatisfy{reverse.contains(Array($0.reversed()))},"反向是实有轨迹的反序")
        let raw=bank.pieces[0].paths[0]
        let xy=Coordinate(Double(raw[0][0])/1e7,Double(raw[0][1])/1e7)
        try check(forward.allSatisfy{RailTrackJourney.metres($0[0],xy)<120},"站内起点")
        print("PASS \(n) dated map scope, line, pins, direction and continuity checks")
    }
}
