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
    public let runs: [Run], gaps: [Gap], brokenJoins: [String]
    public let inferred: [Inferred]
    public var eligibleChoices = [Int:Set<String>]()
    private let ordered: [[Coordinate]?]
    public var matched: Int { runs.reduce(0) { $0 + $1.count } }
    /// 每个区段都有轨迹（核实或自动补全），且相邻区段在车站处相距不超过 1.5 km 时，按区段顺序给出全程轨迹。
    /// 站内的空隙不补画。
    public var assembledLegs: [[Coordinate]]? {
        guard ordered.allSatisfy({ $0 != nil }) else { return nil }
        let legs = ordered.map { $0! }
        guard zip(legs, legs.dropFirst()).allSatisfy({ RailTrackJourney.metres($0.last!, $1.first!) <= 1_500 }) else { return nil }
        return legs
    }

    public init(stops: [String], intervals: [Match]) throws {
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
                                     metres:RailTrackJourney.length(points), choice:choice, kilometres:kilometres))
                placed[i] = points; continue
            case let .verified(points, source):
                guard !source.isEmpty, usable(points) else {
                    flush()
                    missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:"区间轨迹未通过连续性检查"))
                    continue
                }
                if let end = lines.last?.last, RailTrackJourney.metres(end, points[0]) > 120 {
                    flush(); joins.append(stops[i])
                }
                if lines.isEmpty { start = i }
                lines.append(points); sources.insert(source); placed[i] = points; continue
            }
            flush()
            missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:error))
        }
        flush()
        total = intervals.count; runs = ready; gaps = missing; brokenJoins = joins; inferred = guessed; ordered = placed
    }
}
