import Foundation

/// Passenger-stop intervals in their timetable order. This type deliberately has
/// no conversion to a completed journey. A local interval is not proof of a whole ride.
public struct PassportRouteCoverage: Sendable {
    public enum Match: Sendable {
        case verified([Coordinate], source: String)
        case unresolved(String)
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
    public var matched: Int { runs.reduce(0) { $0 + $1.count } }

    public init(stops: [String], intervals: [Match]) throws {
        guard (2...250).contains(stops.count), stops.count == intervals.count + 1,
              stops.allSatisfy({ !$0.isEmpty }) else { throw DataError.invalid("分段结果与历史停站数不符") }
        var ready = [Run](), missing = [Gap](), joins = [String]()
        var start = 0, lines = [[Coordinate]](), sources = Set<String>()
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
            case let .verified(points, source):
                guard !source.isEmpty, (2...250_000).contains(points.count), points.allSatisfy(\.isValid),
                      RailTrackJourney.length(points) > 0,
                      zip(points, points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0, $1) < 2_000 }) else {
                    flush()
                    missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:"区间轨迹未通过连续性检查"))
                    continue
                }
                if let end = lines.last?.last, RailTrackJourney.metres(end, points[0]) > 120 {
                    flush(); joins.append(stops[i])
                }
                if lines.isEmpty { start = i }
                lines.append(points); sources.insert(source); continue
            }
            flush()
            missing.append(.init(id:i,from:stops[i],to:stops[i+1],reason:error))
        }
        flush()
        total = intervals.count; runs = ready; gaps = missing; brokenJoins = joins
    }
}
