import Foundation

/// Dated line-map geometry. A name alone never selects a track: match every
/// operational station, code, line and relative kilometre in both directions.
struct PassportMappedLines: Decodable {
    static let fingerprint = "0d847690c96912a8796f66c698064095bd0e3c5dd4fd0d58bcbf1b9bb0e20108"
    static let shideFingerprint = "f053f54286a34313592290392770ff39ccca7271464fda212fc73b48f9c6e4c6"
    struct Node: Decodable { let name,code:String; let km:Int
        init(from decoder:Decoder)throws {
            var c=try decoder.unkeyedContainer()
            name=try c.decode(String.self);code=try c.decode(String.self);km=try c.decode(Int.self)
        }
    }
    struct Piece: Decodable {let line:String,nodes:[Node],paths:[[[Int]]]}
    let version:Int,start:String,end:String,pieces:[Piece]
    static func load(_ paths:URL, shide:Bool = false)throws -> Self? {
        let file=paths.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(shide ? "passport-shide-202501.json" : "passport-mapped-lines.json")
        guard FileManager.default.fileExists(atPath:file.path) else{return nil}
        let s=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard s.isRegularFile==true,s.isSymbolicLink != true,(1...150_000).contains(s.fileSize ?? 0) else{return nil}
        let raw=try Data(contentsOf:file)
        guard PassportCorridorTrack.hash(raw)==(shide ? shideFingerprint : fingerprint) else{throw DataError.invalid("分期线路地图校验失败")}
        let bank=try JSONDecoder().decode(Self.self,from:raw)
        guard bank.version==1,RailCivilDate.valid(bank.start),RailCivilDate.valid(bank.end),bank.start<=bank.end else{return nil}
        return bank
    }

    func alternatives(_ plan:LuluRoutePlan, origin:String) -> [[Coordinate]]? {
        guard RailCivilDate.valid(origin),start<=origin,origin<=end,
              plan.stopIndices==[0,plan.nodes.count-1],(2...64).contains(plan.nodes.count),
              plan.edges.count==plan.nodes.count-1 else{return nil}
        var states=[0:[[Coordinate]()]]
        for i in 0..<plan.nodes.count-1 {
            guard let prefixes=states.removeValue(forKey:i) else{continue}
            for p in pieces where p.nodes.count>=2 && p.nodes.count<=plan.nodes.count-i {
                let last=i+p.nodes.count-1
                for reverse in [false,true] {
                    let marks=reverse ? Array(p.nodes.reversed()):p.nodes
                    guard marks.enumerated().allSatisfy({ k,n in
                        let r=plan.nodes[i+k]
                        return r.station==n.name && r.code==n.code &&
                            r.kilometre-plan.nodes[i].kilometre==abs(n.km-marks[0].km) &&
                            (k+1==marks.count || plan.edges[i+k].lineName==p.line)
                    }) else{continue}
                    for raw in p.paths {
                        guard raw.count>=2, raw.allSatisfy({$0.count==2}) else{return nil}
                        let coords=raw.map{Coordinate(Double($0[0])/1e7,Double($0[1])/1e7)}
                        let track=reverse ? Array(coords.reversed()):coords
                        for prefix in prefixes {
                            if let end=prefix.last,RailTrackJourney.metres(end,track[0])>120 {continue}
                            let joined=prefix+track
                            if states[last]?.contains(joined) != true {states[last,default:[]].append(joined)}
                            if (states[last]?.count ?? 0)>64{return nil}
                        }
                    }
                }
            }
        }
        return states[plan.nodes.count-1]
    }
}
