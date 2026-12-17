import Foundation

/// Public operating-rail infrastructure. Results are candidates, never historical evidence.
public struct PassengerPhysicalGraph: Sendable {
    public struct Candidate: Sendable {
        public let points: [Coordinate], ways: [Int64], lines: [String]
        public let km: Double
        public let startNode,endNode:Int64
        public let publicService:String?
        public let relation:Int64?
        fileprivate let firstArc,lastArc:Int
    }
    private struct Edge: Decodable, Sendable {
        let a,b,way: Int64
        let name: String
        let direction,preference,fast: Int
        let points: [Coordinate], metres: Double
        init(from decoder: Decoder) throws {
            var c=try decoder.unkeyedContainer()
            a=try c.decode(Int64.self); b=try c.decode(Int64.self); way=try c.decode(Int64.self)
            name=try c.decode(String.self); direction=try c.decode(Int.self); preference=try c.decode(Int.self)
            fast=try c.decode(Int.self)
            var lat=0,lon=0,decoded=[Coordinate](),odd=false,num=0,bits=0
            let encoded=try c.decode(String.self)
            for byte in encoded.utf8 {
                guard (63...126).contains(byte),bits<=30 else {throw DataError.invalid("轨道坐标编码损坏")}
                let v=Int(byte)-63; num |= (v&31)<<bits; bits+=5
                if v>=32 {continue}
                let d=num&1==0 ? num>>1 : ~(num>>1)
                if odd {
                    lon+=d
                    let p=Coordinate(Double(lat)/1e6,Double(lon)/1e6)
                    guard p.isValid else {throw DataError.invalid("无效轨道坐标")}
                    // Keep long straight segments from the OSM way, never interpolate between ways.
                    if let last=decoded.last {
                        let length=RailTrackJourney.metres(last,p)
                        guard length<30_000 else {throw DataError.invalid("轨道节点间距异常")}
                        let chunks=max(1,Int(ceil(length/1000)))
                        for n in 1..<chunks {
                            let f=Double(n)/Double(chunks)
                            decoded.append(Coordinate(last.latitude+(p.latitude-last.latitude)*f,last.longitude+(p.longitude-last.longitude)*f))
                        }
                    }
                    decoded.append(p)
                } else { lat+=d }
                odd.toggle();num=0;bits=0
            }
            guard c.isAtEnd,!odd,bits==0,decoded.count>=2,decoded.count<=200_000,
                  a>0,b>0,a != b,way>0,(-1...1).contains(direction),(-1...1).contains(preference) else {
                throw DataError.invalid("轨道边不完整")
            }
            points=decoded;metres=RailTrackJourney.length(decoded)
        }
    }
    private struct FileData: Decodable {
        let schema:Int,stations:[String:[Int64]],controls:[String:Int],edges:[Edge]
        let crossovers:[Int64]?,witnessedTurns:[[Int64]]?
        let mixedWays:[String:[String]]?,mixedCorridors:[Corridor]?
    }
    private struct Corridor:Decodable, Sendable {let relation:Int64,train:String,path:[Int]}
    private let mixedWays:Set<Int64>, mixedCorridors:[Corridor]
    private struct Turn:Hashable,Sendable {let node,a,b:Int64
        init(_ node:Int64,_ u:Int64,_ v:Int64){self.node=node;a=min(u,v);b=max(u,v)}
    }
    private let crossovers:Set<Int64>, publishedTurns:Set<Turn>
    private let graph: [Edge],adjacent:[Int64:[Int]],stations:[String:[Int64]],control:[Int64:Int]
    private let junctions:Set<Int64>
    public init(data: Data) throws {
        let f=try JSONDecoder().decode(FileData.self,from:data)
        guard f.schema==1,!f.edges.isEmpty,f.edges.count<=500_000 else {throw DataError.invalid("未知的实轨资料格式")}
        graph=f.edges;stations=f.stations
        mixedWays=Set((f.mixedWays ?? [:]).compactMap{ !$0.value.isEmpty ? Int64($0.key):nil })
        mixedCorridors=(f.mixedCorridors ?? []).filter { row in
            row.relation>0 && !row.train.isEmpty && row.path.count<=20000 && row.path.allSatisfy { (1...f.edges.count).contains(absSafe($0)) }
        }
        crossovers=Set(f.crossovers ?? [])
        publishedTurns=Set((f.witnessedTurns ?? []).compactMap{$0.count==4 && $0[3]>0 ? Turn($0[0],$0[1],$0[2]):nil})
        control=Dictionary(uniqueKeysWithValues:f.controls.compactMap{k,v in Int64(k).map{($0,v)}})
        var outgoing=[Int64:[Int]](), incident=[Int64:Int]()
        for (i,e) in f.edges.enumerated() where e.metres>0 {
            incident[e.a,default:0]+=1;incident[e.b,default:0]+=1
            if e.direction >= 0 {outgoing[e.a,default:[]].append(i+1)}
            if e.direction <= 0 {outgoing[e.b,default:[]].append(-i-1)}
        }
        adjacent=outgoing
        junctions=Set(incident.compactMap{$0.value>2 ? $0.key:nil})
    }
    private func edge(_ d:Int)->Edge { graph[abs(d)-1] }
    private func head(_ d:Int)->Int64 {let e=edge(d);return d>0 ? e.b:e.a}
    private func tail(_ d:Int)->Int64 {let e=edge(d);return d>0 ? e.a:e.b}
    private func heading(_ d:Int,arrival:Bool)->Double {
        let pts=edge(d).points
        let start = (d>0) == arrival ? pts.last! : pts.first!
        let order = (d>0) == arrival ? -1 : 1
        var i=order<0 ? pts.count-2 : 1
        while (1..<pts.count-1).contains(i) && RailTrackJourney.metres(start,pts[i])<12 {i+=order}
        let q=pts[i], sign=arrival ? -1.0:1.0
        return atan2(sign*(q.longitude-start.longitude)*cos(start.latitude * .pi/180),sign*(q.latitude-start.latitude))
    }
    private func turn(_ a:Int,_ b:Int)->Bool {
        guard a != -b else{return false}
        let x=edge(a),y=edge(b)
        if x.way==y.way {return true}
        let delta=abs(atan2(sin(heading(a,arrival:true)-heading(b,arrival:false)),cos(heading(a,arrival:true)-heading(b,arrival:false))))*180 / .pi
        let node=head(a), kind=control[node] ?? 0
        // An at-grade diamond is not a turnout. A branch onto another alignment requires
        // a switch; a gentle, common-node continuation also covers untagged OSM way splits.
        if kind==2 || kind==3 {return false}
        if kind==1 {return delta<=83}
        if junctions.contains(node), x.name != y.name || x.name.isEmpty {
            // Some junctions have no switch tag. Require mapped crossover service or a
            // consecutive pair witnessed by a public train relation at this exact node.
            return delta<=32 && (crossovers.contains(x.way) || crossovers.contains(y.way) ||
                publishedTurns.contains(Turn(node,x.way,y.way)))
        }
        return delta<=32
    }
    private struct State {let d:Int,cost:Double}
    private struct Queue {
        var v=[State]()
        mutating func push(_ a:State){v.append(a);var i=v.count-1;while i>0 {let j=(i-1)/2;if v[j].cost<=v[i].cost{break};v.swapAt(i,j);i=j}}
        mutating func pop()->State? {
            guard !v.isEmpty else{return nil}
            if v.count==1{return v.removeLast()}
            let first=v[0];v[0]=v.removeLast();var i=0
            while 2*i+1<v.count {var j=i*2+1;if j+1<v.count,v[j+1].cost<v[j].cost{j+=1};if v[i].cost<=v[j].cost{break};v.swapAt(i,j);i=j}
            return first
        }
    }
    private func search(_ from:[Int64],_ to:Set<Int64>,_ slow:Bool,_ limit:Double,_ penalty:Set<Int64>,entering:Int?=nil,leaving:Int?=nil) throws -> [Int]? {
        var q=Queue(),cost=[Int:Double](),prior=[Int:Int]()
        func weight(_ d:Int)->Double {
            let e=edge(d)
            if slow,e.fast != 0{return .infinity}
            let sign=d>0 ? 1 : -1
            return e.metres*(penalty.contains(e.way) ? 2.1 : 1)*(e.preference == -sign ? 1.14 : 1)
        }
        for n in from {for d in adjacent[n] ?? [] where entering.map({head($0)==n && turn($0,d)}) ?? true {let w=weight(d);if w<limit {cost[d]=w;q.push(.init(d:d,cost:w))}}}
        var visited=0
        while let here=q.pop() {
            if here.cost != cost[here.d]{continue}
            if to.contains(head(here.d)),leaving.map({tail($0)==head(here.d) && turn(here.d,$0)}) ?? true {
                var result=[here.d]
                while let prev=prior[result.last!] { result.append(prev) }
                return result.reversed()
            }
            visited+=1
            if visited%512==0 {try Task.checkCancellation()}
            if visited>180_000{return nil}
            for n in adjacent[head(here.d)] ?? [] where turn(here.d,n) {
                let next=here.cost+weight(n)
                if next<limit,next<cost[n,default:.infinity] {
                    cost[n]=next;prior[n]=here.d;q.push(.init(d:n,cost:next))
                }
            }
        }
        return nil
    }
    private func make(_ route:[Int],service:Corridor?=nil)->Candidate? {
        var points=[Coordinate](),ways=[Int64](),lines=[String]()
        for d in route {
            let e=edge(d), part = d>0 ? e.points:Array(e.points.reversed())
            if let last=points.last, RailTrackJourney.metres(last,part[0])>2 {return nil}
            points.append(contentsOf:points.isEmpty ? part[...]:part.dropFirst())
            if ways.last != e.way {ways.append(e.way)}
            if !e.name.isEmpty,lines.last != e.name{lines.append(e.name)}
        }
        return .init(points:points,ways:ways,lines:lines,km:RailTrackJourney.length(points)/1000,
                     startNode:tail(route[0]),endNode:head(route[route.count-1]),publicService:service?.train,relation:service?.relation,
                     firstArc:route[0],lastArc:route[route.count-1])
    }
    /// A station footprint can locate two separate tracks. It never supplies a track between them.
    public func stationSeparation(at station:String,arrival:Coordinate,departure:Coordinate)->Double? {
        let gap=RailTrackJourney.metres(arrival,departure)
        guard gap<=180,let nodes=stations[RailStationCall.key(station)],!nodes.isEmpty else{return nil}
        let pins=nodes.compactMap{n->Coordinate? in
            guard let d=adjacent[n]?.first else{return nil}
            return d>0 ? edge(d).points.first:edge(d).points.last
        }
        guard pins.contains(where:{RailTrackJourney.metres(arrival,$0)<=125}),
              pins.contains(where:{RailTrackJourney.metres(departure,$0)<=125}) else{return nil}
        return gap
    }
    public func continues(_ left:Candidate,_ right:Candidate)->Bool {
        left.endNode==right.startNode && turn(left.lastArc,right.firstArc)
    }
    /// Keep the same intercity corridor, target platform and legally traversable turn.
    /// Both paths must be traced through the same graph. No station-coordinate connector.
    public func alignedDeparture(_ next:Candidate,after previous:Candidate,at station:String,
                                 train:String,kilometres:Double)->Candidate? {
        guard !continues(previous,next), next.relation==nil, kilometres.isFinite,
              let start=stations[RailStationCall.key(station)],start.contains(previous.endNode),start.contains(next.startNode),
              let a=previous.points.last,let b=next.points.first,stationSeparation(at:station,arrival:a,departure:b) != nil else{return nil}
        let tolerance=max(3,min(20,kilometres*0.12))
        guard let route=try? search([previous.endNode],[next.endNode],!"GDC".contains(train.uppercased().first ?? "K"),
                                    (kilometres+tolerance)*1180,[],entering:previous.lastArc),
              let improved=make(route),continues(previous,improved),!differs(next,improved),
              abs(improved.km-kilometres)<=tolerance,abs(improved.km-next.km)<=1.2 else {return nil}
        return improved
    }
    /// Compare corridors away from station throats. Parallel up/down tracks should not count as two routes.
    private func differs(_ a:Candidate,_ b:Candidate)->Bool {
        func samples(_ p:[Coordinate])->[Coordinate] {
            var r=[p[0]],d=0.0
            for i in 1..<p.count {d+=RailTrackJourney.metres(p[i-1],p[i]);if d>=450{r.append(p[i]);d=0}}
            r.append(p.last!);return r
        }
        func lineKey(_ s:String)->String {
            s.replacingOccurrences(of:"上行",with:"").replacingOccurrences(of:"下行",with:"")
        }
        let namesA=Set(a.lines.map(lineKey)),namesB=Set(b.lines.map(lineKey))
        if !namesA.isEmpty,!namesB.isEmpty,namesA.isDisjoint(with:namesB){return true}
        let x=samples(a.points),y=samples(b.points)
        func away(_ p:[Coordinate],_ q:[Coordinate])->Bool {
            // Compare to line segments, not distant samples: parallel tracks in one
            // corridor are normally close, while an independent route 500 m away is not.
            for s in p {
                let dx=111_195*cos(s.latitude * .pi/180),dy=111_195.0
                var near=false
                for (u,v) in zip(q,q.dropFirst()) {
                    if s.latitude<min(u.latitude,v.latitude)-0.003 || s.latitude>max(u.latitude,v.latitude)+0.003 {continue}
                    let x=(u.longitude-s.longitude)*dx,y=(u.latitude-s.latitude)*dy
                    let vx=(v.longitude-u.longitude)*dx,vy=(v.latitude-u.latitude)*dy
                    let f=max(0,min(1,-(x*vx+y*vy)/max(0.001,vx*vx+vy*vy)))
                    if hypot(x+f*vx,y+f*vy)<240 {near=true;break}
                }
                if !near {return true}
            }
            return false
        }
        return away(x,b.points) || away(y,a.points)
    }
    /// A separately drawn modern corridor: the published service follows this exact ordered
    /// OSM relation. Do not open the high-speed graph to an ordinary train at large.
    private func mixedReference(_ from:Set<Int64>,_ to:Set<Int64>,_ km:Double,_ tol:Double) throws -> Candidate? {
        var answer:Candidate?
        for c in mixedCorridors {
            try Task.checkCancellation()
            let r=c.path
            let starts=r.indices.filter {from.contains(tail(r[$0]))}
            if starts.isEmpty {continue}
            let ends=r.indices.filter {to.contains(head(r[$0]))}
            for i in starts {
                guard let j=ends.first(where:{$0>=i}) else{continue}
                let leg=Array(r[i...j])
                var fast=0.0, ordinary=0.0, coherent=true
                for (k,d) in leg.enumerated() {
                    let e=edge(d)
                    if (e.direction != 0 && (d>0 ? 1 : -1) != e.direction) ||
                        (k>0 && (head(leg[k-1]) != tail(d) || !turn(leg[k-1],d))) {coherent=false;break}
                    if e.fast != 0 {
                        if !mixedWays.contains(e.way){coherent=false;break};fast+=e.metres
                    } else {ordinary+=e.metres}
                }
                guard coherent,fast>0,fast<=25_000,ordinary>=20_000,fast<=ordinary/3,
                      abs((fast+ordinary)/1000-km)<=tol,let choice=make(leg,service:c) else{continue}
                if let other=answer {
                    if differs(other,choice){return nil}
                    if abs(other.km-km)<=abs(choice.km-km){continue}
                }
                answer=choice
            }
        }
        return answer
    }
    /// Lower confidence than reference(): the timetable may lack tariff
    /// distances or leave more than one plausible alignment.
    public func illustrative(from:String,to:String,train:String,km:Double?,minutes:Int?,maximum:Double) throws -> Candidate? {
        guard maximum.isFinite,maximum>0,
              let a=stations[RailStationCall.key(from)],let b=stations[RailStationCall.key(to)],
              !a.isEmpty,!b.isEmpty,Set(a).isDisjoint(with:b) else{return nil}
        let slow=NationalJourneyPaths.family(train)==4
        guard let r=try search(a,Set(b),slow,min(1400,maximum)*1180,[]),
              let c=make(r),c.km<=maximum,c.km>0.3,
              km.map({abs($0-c.km)<=max(5,0.22*$0)}) ?? true,
              minutes.map({NationalJourneyPaths.plausibleReference(c.km,train:train,minutes:$0,fare:nil)}) ?? true
        else{return nil}
        return c
    }
    public func reference(from:String,to:String,train:String,kilometres:Double,plan:LuluRoutePlan?=nil) throws -> Candidate? {
        guard kilometres.isFinite,(0.2...1300).contains(kilometres),
              let a=stations[RailStationCall.key(from)],let b=stations[RailStationCall.key(to)],
              !a.isEmpty,!b.isEmpty,Set(a).isDisjoint(with:Set(b)) else { return nil }
        let slow = !"GDC".contains(train.uppercased().first ?? "K")
        let tol=max(3,min(20,kilometres*0.12)),cap=(kilometres+tol)*1000
        guard let r=try search(a,Set(b),slow,cap*1.18,[]),let candidate=make(r),
              abs(candidate.km-kilometres)<=tol else{
            guard slow,plan==nil else{return nil}
            return try mixedReference(Set(a),Set(b),kilometres,tol)
        }
        if let plan {
            // Replay ordered dated waypoints. Unknown intermediate calls cannot certify this alternative.
            let traversed=[tail(r[0])] + r.map(head)
            guard plan.edges.count+1==plan.nodes.count, plan.nodes.count>=2 else{return nil}
            var marks=[0], cursor=1
            for mark in plan.nodes.dropFirst().dropLast() {
                guard let ids=stations[RailStationCall.key(mark.station)],cursor<traversed.count,
                      let next=traversed[cursor...].firstIndex(where:Set(ids).contains) else{return nil}
                marks.append(next);cursor=next+1
            }
            func key(_ s:String)->String {
                s.replacingOccurrences(of:"上行",with:"").replacingOccurrences(of:"下行",with:"").replacingOccurrences(of:"铁路",with:"线")
            }
            marks.append(r.count)
            for (i,event) in plan.edges.enumerated() {
                let lo=marks[i],hi=marks[i+1]
                let expected=Set(([event.lineName]+event.aliases).map(key).filter{!$0.isEmpty})
                guard lo<hi,r[lo..<hi].allSatisfy({expected.contains(key(edge($0).name))}) else{return nil}
            }
        }
        // Penalise the first route's central ways rather than reverse-guessing train direction.
        // A geometrically different, fare-compatible second corridor stays unresolved.
        let middle=Array(r.dropFirst(r.count/5).dropLast(r.count/5))
        if let alt=try search(a,Set(b),slow,cap*2.25,Set(middle.map{edge($0).way})),alt != r,
           let other=make(alt),abs(other.km-kilometres)<=tol,differs(candidate,other) {return nil}
        return candidate
    }
}

private func absSafe(_ i:Int)->Int { i == Int.min ? 0:abs(i) }
