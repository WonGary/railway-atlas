import Foundation

/// Passenger-stop intervals in their timetable order. Verified intervals and
/// auto-matched ones stay apart: a ride assembled with auto-matched intervals is
/// shown as auto-completed, never as verified.
public struct PassportRouteCoverage: Sendable {
    public enum Match: Sendable {
        case verified([Coordinate], source: String)
        /// 从现行公开轨迹中按车型和计价里程自动选取，或由用户改选的区段。不是核实结果。
        case inferred([Coordinate], source: String, manual: Bool, choice: String, kilometres: Double?)
        case unresolved(String)
    }
    public struct Inferred: Identifiable, Sendable {
        public let id: Int
        public let from, to, source: String
        public let manual: Bool
        public let metres: Double
        /// The actual geometry selected for this interval, including geometry absent from the train index.
        public let points: [Coordinate]
        /// 所选候选的编号，与 `NationalJourneyPaths.MapAlternative.id` 一致。
        public let choice: String
        /// 历史停站给出的计价里程，用于列候选。
        public let kilometres: Double?
    }
    public struct Run: Identifiable, Sendable {
        public let id: Int
        public let from, to: String
        public let legs: [[Coordinate]]
        public let sources: [String]
        public var count: Int { legs.count }
    }
    public struct Gap: Identifiable, Sendable {
        public let id: Int
        public let from, to, reason: String
    }
    public let total: Int
    public let brokenJoinIndices: [Int]
    public let runs: [Run], gaps: [Gap], brokenJoins: [String]
    public let inferred: [Inferred]
    /// An endpoint on each side is located inside the named station; its individual track is still unknown.
    public struct StationSeam:Sendable {public let station:String;public let metres:Double;public let stopIndex:Int}
    public let stationSeams:[StationSeam]
    /// Passenger information only. Never used to compute geometry, joins or mileage.
    public var stationNotes=[Int:String]()
    public var routeNotes=[String]()
    /// A reference from a different edition can complete the picture but
    /// cannot qualify the entire ride for mileage stamps.
    public var overviewOnly = false
    public let stopNames: [String]
    public var eligibleChoices = [Int:Set<String>]()
    public var referenceChoices = [Int:[NationalJourneyPaths.MapAlternative]]()
    public var needsReview:Bool { !gaps.isEmpty || brokenJoinIndices.contains{!overviewJoinIndices.contains($0)} }
    private let ordered: [[Coordinate]?]
    private let overviewOrdered:[[Coordinate]?]
    public let overviewJoinIndices:Set<Int>
    public var overviewLegs:[[Coordinate]] {overviewOrdered.compactMap{$0}}
    public var overviewReferenceLegs:[[Coordinate]] {overviewLegs.enumerated().compactMap{referenceDrawingIndices.contains($0.offset) ? $0.element:nil}}
    public func overviewJoinMetres(at i:Int)->Double? {
        guard i>0,i<overviewOrdered.count,let a=overviewOrdered[i-1]?.last,let b=overviewOrdered[i]?.first else{return nil}
        return RailTrackJourney.metres(a,b)
    }
    public var matched: Int { runs.reduce(0) { $0 + $1.count } }
    /// The detail map can display independent legs even when the station join is unproven.
    public var drawableLegs: [[Coordinate]] { ordered.compactMap { $0 } }
    public var drawnFrom: String { ordered.firstIndex { $0 != nil }.map { stopNames[$0] } ?? "" }
    public var drawnTo: String { ordered.lastIndex { $0 != nil }.map { stopNames[$0+1] } ?? "" }
    public var referenceDrawingIndices: Set<Int> {
        let ids = Set(inferred.map(\.id))
        return Set(ordered.indices.filter { ordered[$0] != nil }.enumerated().compactMap { ids.contains($0.element) ? $0.offset : nil })
    }
    public var assembledLegs: [[Coordinate]]? {
        guard !overviewOnly, brokenJoins.isEmpty, gaps.isEmpty else { return nil }
        return drawableLegs
    }

    public init(stops: [String], intervals: [Match], physicalEnds:[Int:(Int64,Int64)] = [:],
                conflictingTurns:Set<Int>=[],stationSeparation:[Int:Double]=[:],approaches:[Int:[Coordinate]]=[:]) throws {
        guard (2...250).contains(stops.count), stops.count == intervals.count + 1,
              stops.allSatisfy({ !$0.isEmpty }) else { throw DataError.invalid("分段结果与历史停站数不符") }
        var ready = [Run](), missing = [Gap](), joins = [String](), guessed = [Inferred]()
        var placed = [[Coordinate]?](repeating: nil, count: intervals.count)
        var start = 0, lines = [[Coordinate]](), sources = Set<String>()
        func usable(_ points: [Coordinate]) -> Bool {
            (2...250_000).contains(points.count) && points.allSatisfy(\.isValid) && RailTrackJourney.length(points) > 0 &&
                zip(points, points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0, $1) < 2_000 })
        }
        func flush() {
            if !lines.isEmpty {
                ready.append(.init(id: start, from: stops[start], to: stops[start + lines.count],
                                   legs: lines, sources: sources.sorted()))
            }
            lines.removeAll(); sources.removeAll()
        }
        for (i, item) in intervals.enumerated() {
            let error: String
            switch item {
            case .unresolved(let reason): error = reason
            case let .inferred(points, source, manual, choice, kilometres):
                flush()
                guard !source.isEmpty, usable(points) else {
                    missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:"区间轨迹未通过连续性检查"))
                    continue
                }
                guessed.append(.init(id:i, from:stops[i], to:stops[i+1], source:source, manual:manual,
                                     metres:RailTrackJourney.length(points), points:points, choice:choice, kilometres:kilometres))
                placed[i] = points; continue
            case let .verified(points, source):
                guard !source.isEmpty, usable(points) else {
                    flush()
                    missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:"区间轨迹未通过连续性检查"))
                    continue
                }
                if let end = lines.last?.last, RailTrackJourney.metres(end, points[0]) > 120 {
                    flush()
                }
                if lines.isEmpty { start = i }
                lines.append(points); sources.insert(source); placed[i] = points; continue
            }
            flush()
            missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:error))
        }
        flush()
        var seams=[StationSeam](), joinIndices=[Int]()
        for i in 1..<placed.count {
            guard let a=placed[i-1]?.last,let b=placed[i]?.first else {continue}
            let left=physicalEnds[i-1],right=physicalEnds[i]
            if left != nil || right != nil {
                if left == nil || right == nil || left?.1 != right?.0 || conflictingTurns.contains(i) {
                    joins.append(stops[i]); joinIndices.append(i)
                    if let m=stationSeparation[i],m.isFinite,(0...180).contains(m) {seams.append(.init(station:stops[i],metres:m,stopIndex:i))}
                    else if let part=approaches[i],usable(part),part.first==a,part.last==b {
                        seams.append(.init(station:stops[i],metres:RailTrackJourney.metres(a,b),stopIndex:i))
                    }
                }
            } else if RailTrackJourney.metres(a,b)>120 {
                joins.append(stops[i]); joinIndices.append(i)
                if let p=approaches[i],usable(p),p.first==a,p.last==b {
                    seams.append(.init(station:stops[i],metres:RailTrackJourney.metres(a,b),stopIndex:i))
                } else if let m=stationSeparation[i],(120...800).contains(m),abs(m-RailTrackJourney.metres(a,b))<1 {
                    seams.append(.init(station:stops[i],metres:m,stopIndex:i))
                }
            }
        }
        // Cartographic generalization only. Align the reference approach with the known
        // rail endpoint and fade the lateral shift over the station throat. Never draw a
        // line sideways across tracks, modify verified geometry, or seal an interstation gap.
        var overview=placed,joined=Set<Int>()
        let refs=Set(guessed.map(\.id))
        func align(_ index:Int,atStart:Bool,to anchor:Coordinate) {
            guard var p=overview[index],p.count>=2 else{return}
            if !atStart {p.reverse()}
            let old=p[0],fade=min(max(300,RailTrackJourney.metres(old,anchor)*2),RailTrackJourney.length(p)*0.40)
            guard fade>0 else{return}
            var dist=0.0,previous=old
            for n in p.indices.dropLast() {
                let q=p[n];dist+=RailTrackJourney.metres(previous,q);previous=q
                if dist>=fade{break}
                let w=1-dist/fade
                p[n]=n==0 ? anchor:Coordinate(q.latitude+(anchor.latitude-old.latitude)*w,q.longitude+(anchor.longitude-old.longitude)*w)
            }
            if !atStart {p.reverse()}
            overview[index]=p
        }
        for seam in seams {
            let i=seam.stopIndex
            if let part=approaches[i], !conflictingTurns.contains(i),let left=overview[i-1],let right=overview[i],
               usable(part),part.first==left.last,part.last==right.first,refs.contains(i) || refs.contains(i-1) {
                if refs.contains(i) {overview[i]=Array(part.dropLast())+right}
                else {overview[i-1]=left+part.dropFirst()}
                joined.insert(i);continue
            }
            guard !conflictingTurns.contains(i),let a=placed[i-1]?.last,let b=placed[i]?.first,
                  RailTrackJourney.metres(a,b)<=800,refs.contains(i)||refs.contains(i-1) else{continue}
            if RailTrackJourney.metres(a,b)>180,refs.contains(i),refs.contains(i-1) {
                let mid=Coordinate((a.latitude+b.latitude)/2,(a.longitude+b.longitude)/2)
                align(i-1,atStart:false,to:mid)
                align(i,atStart:true,to:mid)
                if overview[i-1]?.last==overview[i]?.first {joined.insert(i)}
                continue
            }
            if !refs.contains(i-1) || (refs.contains(i) && physicalEnds[i-1] != nil) {align(i,atStart:true,to:a)}
            else {align(i-1,atStart:false,to:b)}
            if overview[i-1]?.last==overview[i]?.first {joined.insert(i)}
        }
        overviewOrdered=overview;overviewJoinIndices=joined;brokenJoinIndices=joinIndices
        stopNames = stops; total = intervals.count; runs = ready; gaps = missing; brokenJoins = joins; stationSeams=seams; inferred = guessed; ordered = placed
    }
}
