import Foundation
import CryptoKit

/// An independent, signed-by-content mapping from *entire directed operating alignments*
/// to original, published GTFS geometry. It supplies neither the train nor its date.
struct PassportCorridorTrack:Decodable {
    let version:Int, edition:String, indexSHA256:String
    let shapes:[String], pairs:[String:[String:[Int]]]
    static let fingerprint="21b240c6b6691b0c1776151b7d52e5853a7770f36d01499b0e843bba9b96008a"
    static func hash(_ data:Data) -> String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    static func load(_ paths:URL) throws -> Self? {
        let root=paths.deletingLastPathComponent(), name="passport-track-witnesses.json"
        let options=[root.appendingPathComponent(name),root.deletingLastPathComponent().appendingPathComponent(name)]
        guard let url=options.first(where:{FileManager.default.fileExists(atPath:$0.path)}) else{return nil}
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,(1...12_000_000).contains(size) else{return nil}
        let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
        guard hash(bytes)==fingerprint else{throw DataError.invalid("全国径路对照表校验失败")}
        let bank=try JSONDecoder().decode(Self.self,from:bytes)
        guard bank.version==1,bank.indexSHA256==hash(try Data(contentsOf:paths.appendingPathComponent("index.json"))) else{return nil}
        return bank
    }
    static func signature(_ p:LuluRoutePlan,_ a:Int,_ b:Int)->String {
        let text=(a...b).map{i in "\(p.nodes[i].station)\t\(p.nodes[i].kilometre-p.nodes[a].kilometre)\t\(i<b ? p.edges[i].lineName : "")"}.joined(separator:"\n")
        return hash(Data(text.utf8))
    }
    /// Cover every operating edge without detours, loops or jumps to an unrelated track.
    /// Repeated witnesses and different partitions must agree geometrically; no shortest-path ranking.
    func points(plan:LuluRoutePlan,leg:Int,pins:[String:Coordinate],
                decode:(String)->[Coordinate]?,agree:([[Coordinate]],Coordinate,Coordinate)->[Coordinate]?)throws -> [Coordinate]? {
        try alternatives(plan:plan,leg:leg,pins:pins,decode:decode,agree:agree)?.first
    }
    func alternatives(plan:LuluRoutePlan,leg:Int,pins:[String:Coordinate],
                      decode:(String)->[Coordinate]?,agree:([[Coordinate]],Coordinate,Coordinate)->[Coordinate]?)throws -> [[Coordinate]]? {
        let a=plan.stopIndices[leg],b=plan.stopIndices[leg+1]
        guard b>a,b-a<=180,let start=pins[plan.nodes[a].station],let end=pins[plan.nodes[b].station] else{return nil}
        typealias Step=(to:Int,points:[Coordinate])
        var edges=[Int:[Step]](), count=0
        for i in a..<b {
            for j in (i+1)...b {
                let x=plan.nodes[i].station,y=plan.nodes[j].station
                guard let byPath=pairs[x+"\u{1f}"+y],let refs=byPath[Self.signature(plan,i,j)] else{continue}
                for ref in refs {
                    guard shapes.indices.contains(abs(ref)-1),let p=decode(shapes[abs(ref)-1]) else{return nil}
                    let points=ref>0 ? p:Array(p.reversed())
                    guard points.count>=2 else{return nil}
                    // A named timetable stop is required at either end of every original leg.
                    if let pin=pins[x],RailTrackJourney.metres(points[0],pin)>650 {continue}
                    if let pin=pins[y],RailTrackJourney.metres(points.last!,pin)>650 {continue}
                    edges[i,default:[]].append((j,points));count+=1
                    if count>1000{return nil}
                }
            }
        }
        // Long corridors have exponentially many partitions of the same railway. Start with
        // the longest published spans; never substitute a different alignment or an unobserved chord.
        // Check all alternatives of the selected partition, including station-end continuity.
        func assemble(_ i:Int,_ budget:inout Int)->[[Coordinate]]? {
            if i==b{return [[]]}
            guard budget>0 else{return nil};budget-=1
            let local=Dictionary(grouping:edges[i] ?? [],by:\.to)
            for j in local.keys.sorted(by:>) {
                guard let tail=assemble(j,&budget),!tail.isEmpty,let options=local[j] else{continue}
                let curves=options.map(\.points)
                if curves.count>1 {
                    // Ambiguous shapes for one proven line are not resolved by choosing the first.
                    guard let p=pins[plan.nodes[i].station],let q=pins[plan.nodes[j].station],
                          agree(curves,p,q) != nil else{return nil}
                }
                var result=[[Coordinate]]()
                for u in curves {
                    for v in tail {
                        if let first=v.first,RailTrackJourney.metres(u.last!,first)>120 {continue}
                        let joined=u+v
                        if !result.contains(joined) {result.append(joined)}
                        if result.count>64 || joined.count>250_000 {return nil}
                    }
                }
                if !result.isEmpty {return result}
            }
            return nil
        }
        var budget=400
        guard let routes=assemble(a,&budget),!routes.isEmpty else{return nil}
        guard let representative=agree(routes,start,end) else{return nil}
        return [representative]+routes.filter{$0 != representative}
    }
}
