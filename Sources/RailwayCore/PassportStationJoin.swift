import Foundation

/// Align two *already verified* stop intervals if their station cuts overlap on the
/// same directed track. Remove duplicate metres only; never draw a connector.
public enum PassportStationJoin {
    /// A through railway may be split at different station markers. Follow a short
    /// portion of a single mapped rail only when both tangents agree.
    public static func stationRail(_ shape:[Coordinate], incoming:[Coordinate], outgoing:[Coordinate],
                                   pin:Coordinate) -> [Coordinate]? {
        let m=RailTrackJourney.metres
        guard pin.isValid,shape.count>=2,let a=incoming.last,let b=outgoing.first,
              (120...800).contains(m(a,b)),m(pin,a)<800,m(pin,b)<800,
              let u=incoming.reversed().first(where:{m($0,a)>80}),
              let v=outgoing.first(where:{m($0,b)>80}) else{return nil}
        let cosLat=cos(pin.latitude * .pi/180)
        func direction(_ p:Coordinate,_ q:Coordinate) -> (Double,Double) {
            let x=(q.longitude-p.longitude)*cosLat,y=q.latitude-p.latitude
            let scale=max(1e-12,hypot(x,y))
            return (x/scale,y/scale)
        }
        func dot(_ p:(Double,Double),_ q:(Double,Double))->Double {p.0*q.0+p.1*q.1}
        let axis=direction(a,b)
        guard dot(direction(u,a),axis)>0.85,dot(axis,direction(b,v))>0.85 else{return nil}
        func cut(_ at:Coordinate)->(Double,Coordinate)? {
            var best:(Double,Coordinate)?,error=40.0
            for i in 1..<shape.count {
                let p=shape[i-1],q=shape[i]
                let dx=(q.longitude-p.longitude)*cosLat,dy=q.latitude-p.latitude
                let denominator=dx*dx+dy*dy
                guard denominator>0 else{continue}
                let f=min(1,max(0,((at.longitude-p.longitude)*cosLat*dx+(at.latitude-p.latitude)*dy)/denominator))
                let point=Coordinate(p.latitude+f*dy,p.longitude+f*(q.longitude-p.longitude))
                let distance=m(at,point)
                if distance<error {best=(Double(i-1)+f,point);error=distance}
            }
            return best
        }
        guard let (start,p)=cut(a),let (end,q)=cut(b),abs(end-start)>0.00001,
              dot(direction(p,q),axis)>0.94 else{return nil}
        let lo=Int(floor(min(start,end)))+1,hi=Int(ceil(max(start,end)))
        var middle=Array(shape[lo..<hi])
        if end<start {middle.reverse()}
        let points=[a]+middle+[b]
        guard RailTrackJourney.length(points)<m(a,b)*1.12,
              points.allSatisfy({m($0,pin)<850}),
              zip(points,points.dropFirst()).allSatisfy({m($0,$1)<15 || dot(direction($0,$1),axis)>0.7})
        else{return nil}
        return points
    }
    private static let range = 260.0, crossTrack = 9.0
    private struct Window {
        let vertices: [Coordinate], s: [Double]
        init?(_ input: ArraySlice<Coordinate>, reversed: Bool) {
            var pts = [Coordinate](), marks = [Double]()
            var index = reversed ? input.endIndex-1 : input.startIndex, length = 0.0
            while input.indices.contains(index) {
                let p = input[index]
                guard p.isValid, pts.count < 512 else { return nil }
                if let last = pts.last {
                    let d = RailTrackJourney.metres(last,p)
                    guard d.isFinite, d < 2000 else { return nil }
                    length += d
                }
                pts.append(p); marks.append(length)
                // Look beyond the maximum permitted cut so a second pass near the
                // same vertex, just outside that range, cannot be mistaken for a unique cut.
                if length >= 2*range { break }
                index += reversed ? -1 : 1
            }
            guard pts.count>=2, length>0 else { return nil }
            vertices=pts; s=marks
        }
        func point(_ along: Double) -> Coordinate {
            let i = s.firstIndex(where: { $0 >= along }) ?? (s.count-1)
            guard i>0, s[i]>s[i-1] else { return vertices[i] }
            let t=(along-s[i-1])/(s[i]-s[i-1]), a=vertices[i-1], b=vertices[i]
            return .init(a.latitude+t*(b.latitude-a.latitude), a.longitude+t*(b.longitude-a.longitude))
        }
        struct Cut { let at: Double, segment: Int, point: Coordinate, error: Double }
        func uniqueCut(_ target: Coordinate) -> Cut? {
            var best: Cut?, minS=Double.infinity, maxS = -Double.infinity
            let c=cos(target.latitude * .pi/180)
            for i in 1..<s.count where s[i]>s[i-1] && s[i-1]<=2*range {
                let a=vertices[i-1], b=vertices[i], x=(b.longitude-a.longitude)*c, y=b.latitude-a.latitude
                let t=min(1,max(0,((target.longitude-a.longitude)*c*x+(target.latitude-a.latitude)*y)/(x*x+y*y)))
                let p=Coordinate(a.latitude+t*y,a.longitude+t*(b.longitude-a.longitude))
                let error=RailTrackJourney.metres(p,target), at=s[i-1]+t*(s[i]-s[i-1])
                guard at<=2*range, error<=crossTrack else {continue}
                minS=min(minS,at); maxS=max(maxS,at)
                if best == nil || error<best!.error {best = .init(at:at, segment:i, point:p,error:error)}
            }
            guard let best,best.at<=range,maxS-minS<=2*crossTrack else {return nil}
            return best
        }
    }

    public static func trimmedArrival(_ arrival: [Coordinate], departing: [Coordinate], station: Coordinate) -> [Coordinate]? {
        guard arrival.count>=2, departing.count>=2, station.isValid,
              let a=arrival.last, let b=departing.first else {return nil}
        let gap=RailTrackJourney.metres(a,b)
        guard gap>120, gap<=range, RailTrackJourney.metres(a,station)<=350,
              RailTrackJourney.metres(b,station)<=350,
              let incoming=Window(arrival[...],reversed:true), let outgoing=Window(departing[...],reversed:false),
              let first=incoming.uniqueCut(b), let last=outgoing.uniqueCut(a),
              abs(first.at-gap)<=max(4,gap*0.03), abs(last.at-first.at)<=max(4,gap*0.03),
              let start=arrival.first, RailTrackJourney.metres(start,first.point)>120 else {return nil}
        // Compare every original vertex *and* regular samples in the shared stretch.
        // Paths running the wrong way, crossing, doubling back, or taking a siding
        // must not be joined merely because a station marker or one vertex is close.
        let n=Int(ceil(max(first.at,last.at)/10))
        var fractions=(0...n).map{Double($0)/Double(n)}
        fractions += incoming.s.filter{$0>0 && $0<first.at}.map{1-$0/first.at}
        fractions += outgoing.s.filter{$0>0 && $0<last.at}.map{$0/last.at}
        guard fractions.allSatisfy({
            RailTrackJourney.metres(incoming.point(first.at*(1-$0)),outgoing.point(last.at*$0))<=crossTrack
        }) else {return nil}
        let keep=arrival.count-first.segment
        var trimmed=Array(arrival.prefix(keep))
        if trimmed.last != first.point {trimmed.append(first.point)}
        return trimmed.count>=2 ? trimmed:nil
    }

    /// A separate, dated map witness for a specific transverse station marker tail.
    /// Independent of the overlap rule. Only remove the last GTFS edge at a shared vertex.
    /// OSM way 353799885 v5, nodes 3596045879 / 3596045867; see the public source receipt.
    public static func mappedStationCut(_ arrival:[Coordinate],departing:[Coordinate],station:String,pin:Coordinate,
                                        origin:String,atlasEdition:String) -> [Coordinate]? {
        guard station=="郑州东", atlasEdition=="2026-11-24", RailCivilDate.valid(origin),
              "2026-03-01"<=origin, origin<="2026-04-01", arrival.count>=3, departing.count>=2, pin.isValid else{return nil}
        let joint=Coordinate(34.75985,113.77203), tail=Coordinate(34.75998,113.77397)
        let south=Coordinate(34.7581694,113.7721234), north=Coordinate(34.7622428,113.7718340)
        guard arrival.last==tail,arrival[arrival.count-2]==joint,departing.first==joint,
              RailTrackJourney.metres(pin,joint)<230, RailTrackJourney.metres(pin,tail)<230 else{return nil}
        func projectToWay(_ p:Coordinate) -> (axis:Double,error:Double) {
            let c=cos(joint.latitude * .pi/180),x=(north.longitude-south.longitude)*c,y=north.latitude-south.latitude
            let px=(p.longitude-south.longitude)*c,py=p.latitude-south.latitude,den=x*x+y*y
            let t=(px*x+py*y)/den
            let r=Coordinate(south.latitude+t*y,south.longitude+t*(north.longitude-south.longitude))
            return (t,RailTrackJourney.metres(r,p))
        }
        let before=arrival[arrival.count-3], after=departing[1], start=projectToWay(joint)
        var indices=[Double]()
        for p in [before,after] {
            let extent=RailTrackJourney.metres(joint,p)
            guard p.isValid,(180..<2000).contains(extent) else{return nil}
            let t=180/extent
            let q=Coordinate(joint.latitude+t*(p.latitude-joint.latitude), joint.longitude+t*(p.longitude-joint.longitude))
            let v=projectToWay(q)
            guard (0...1).contains(v.axis),v.error<=6 else{return nil}
            indices.append(v.axis)
        }
        guard (0...1).contains(start.axis),start.error<=6,
              indices[0]>start.axis, start.axis>indices[1],projectToWay(tail).error>150 else{return nil}
        return Array(arrival.dropLast())
    }
}
