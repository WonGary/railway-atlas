import Foundation
import RailwayCore

enum PassportActivityKind: String, Codable, CaseIterable {
    case browsed, simulated
    var title: String { self == .browsed ? "浏览" : "模拟" }
}

struct PassportActivity: Identifiable, Codable {
    enum Subject: Codable {
        case segment(RailJourney)
        case feature(key: String, name: String, station: Bool)
    }
    var id = UUID()
    let kind: PassportActivityKind
    let subject: Subject
    var opened = Date()

    var key: String {
        switch subject {
        case .segment(let journey): "\(kind.rawValue)/segment/\(journey.duplicateKey)"
        case .feature(let key, _, let station): "\(kind.rawValue)/\(station ? "station" : "line")/\(key)"
        }
    }

    var candidate: RailJourney? {
        guard case .segment(let journey) = subject else { return nil }
        return Self.pending(journey, source: "\(kind.title)区间")
    }

    static func pending(_ input: RailJourney, source: String) -> RailJourney {
        var result = RailJourney(date: input.date, train: input.train, from: input.from, to: input.to,
                                 departure: input.departure, status: .needsReview, source: source)
        result.timetable = input.timetable
        return result
    }

    static func segment(_ timetable: RailTimetable, from: String, to: String) throws -> RailJourney {
        let ranges = RailStationCall.ranges(in: timetable.stops.map(\.station), from: from, to: to)
        guard ranges.count == 1 else { throw DataError.invalid("请选择具体的上车和下车站次") }
        return try segment(timetable, indices: ranges[0])
    }

    static func segment(_ timetable: RailTimetable, indices: ClosedRange<Int>) throws -> RailJourney {
        let section = try timetable.passengerSection(indices: indices)
        var saved = timetable
        saved.selectedSection = indices
        return RailJourney(date: section.serviceDate, train: section.train,
                                 from: timetable.stops[indices.lowerBound].stationKey, to: timetable.stops[indices.upperBound].stationKey,
                                 departure: RailTimetable.clock(Double(section.start * 60), includeSeconds: false),
                                 source: "车次区间", timetable: saved)
    }
}

struct PassportFootprint {
    struct Section: Identifiable {
        let journey: RailJourney
        let legs: [[Coordinate]]
        let metres: Double
        var evidence: RailEvidence?
        /// 由逐段结果拼成（含自动补全或站内未接通的区段），不是整段核实的径路。
        var assembled = false
        var usesWholeRideChoice = false
        var eligibleChoices = [Int:Set<String>]()
        var referenceChoices = [Int:[NationalJourneyPaths.MapAlternative]]()
        var inferred: [PassportRouteCoverage.Inferred] = []
        var inferredMetres: Double { inferred.reduce(0) { $0 + $1.metres } }
        var id: UUID { journey.id }
    }
    struct Missing: Identifiable {
        let journey: RailJourney
        let reason: String
        var timetable: HistoricalPassengerRoutes.Evidence?
        var coverage: PassportRouteCoverage?
        var coverageIssue: String?
        var id: UUID { journey.id }
    }
    /// Drawing only. A partially located trip never enters `sections` or earns distance stamps.
    struct MapRide: Identifiable {
        let journey:RailJourney, from:String, to:String
        let legs:[[Coordinate]], dashed:Set<Int>
        let drawMetres:Double, referenceMetres:Double
        let partial:Bool
        var id:UUID {journey.id}
        init(_ s:Section) {
            journey=s.journey;from=s.journey.from;to=s.journey.to;legs=s.legs
            dashed=Set(s.inferred.map(\.id));drawMetres=s.metres;referenceMetres=s.inferredMetres;partial=false
        }
        init?(_ item:Missing) {
            guard let c=item.coverage,!c.drawableLegs.isEmpty else{return nil}
            journey=item.journey;from=c.drawnFrom;to=c.drawnTo;dashed=c.referenceDrawingIndices
            let geometry=c.overviewLegs
            legs=geometry.map(PassportFootprint.displayLeg)
            drawMetres=c.drawableLegs.reduce(0){$0+RailTrackJourney.length($1)}
            referenceMetres=c.inferred.reduce(0){$0+$1.metres}
            // The map's “未接全” label describes a visible gap. A complete reference
            // drawing still stays in the review list and earns no extra mileage.
            partial = c.needsReview
        }
        var verifiedLegs:[[Coordinate]] {legs.enumerated().compactMap{dashed.contains($0.offset) ? nil:$0.element}}
        var referenceLegs:[[Coordinate]] {legs.enumerated().compactMap{dashed.contains($0.offset) ? $0.element:nil}}
    }
    private(set) var mapRides:[MapRide]=[]
    let confirmed: [RailJourney]
    var sections: [Section] = []
    var missing: [Missing] = []
    var unresolved: [Missing] {missing.filter{$0.coverage?.needsReview != false}}
    func selectedRides(_ focus: UUID?) -> [MapRide] {
        guard let focus, let selected = mapRides.first(where: { $0.id == focus }) else { return mapRides }
        return [selected]
    }
    var metres: Double { sections.reduce(0) { $0 + $1.metres } }
    /// 自动补全的区段长度；里程章只按核实部分（`metres - inferredMetres`）发放。
    var inferredMetres: Double { sections.reduce(0) { $0 + $1.inferredMetres } }
    var stations: [String] { Set(confirmed.flatMap { [$0.from, $0.to] }).sorted() }

    @MainActor
    static func load(_ records: [RailJourney], reusing previous: Self? = nil,
                     timetableEvidence: ((RailJourney) async throws -> HistoricalPassengerRoutes.Evidence?)? = nil,
                     partialRoute: ((RailJourney, HistoricalPassengerRoutes.Evidence) async throws -> PassportRouteCoverage?)? = nil,
                     riderRoute: ((RailJourney) async throws -> PassportRouteCoverage?)? = nil,
                     route: (RailJourney) async throws -> RailTrackJourney) async throws -> Self {
        var result = Self(confirmed: records.filter(\.isPersonalTravel))
        let cached = Dictionary(uniqueKeysWithValues: (previous?.sections ?? []).map { ($0.id, $0) })
        for journey in result.confirmed {
            try Task.checkCancellation()
            // 拼成的区段每次重算，用户改选参考径路后能立即生效。
            if let section = cached[journey.id], section.journey == journey, !section.assembled {
                result.sections.append(section)
                continue
            }
            do {
                let track = try await route(journey)
                guard track.serviceDate == journey.date, track.stations.first.map(RailStationCall.key) == RailStationCall.key(journey.from),
                      track.stations.last.map(RailStationCall.key) == RailStationCall.key(journey.to),
                      track.legs.count == track.stations.count - 1, !track.legs.isEmpty else {
                    throw DataError.invalid("径路的上下车站与记录不符")
                }
                // Measure the original geometry. Only the drawing uses the smaller copy.
                let section = await Task.detached(priority: .utility) {
                    Section(journey: journey, legs: track.legs.map(Self.displayLeg), metres: track.distance,evidence:track.source)
                }.value
                result.sections.append(section)
            } catch {
                try Task.checkCancellation()
                let routeIssue = error.localizedDescription
                var evidence: HistoricalPassengerRoutes.Evidence?
                var coverage: PassportRouteCoverage?
                var issue: String?
                do {
                    evidence = try await timetableEvidence?(journey)
                    try Task.checkCancellation()
                    if let evidence, let partialRoute { coverage = try await partialRoute(journey, evidence) }
                    else if evidence == nil, let riderRoute {
                        coverage = try await riderRoute(journey)
                    }
                } catch {
                    try Task.checkCancellation()
                    issue = error.localizedDescription
                }
                try Task.checkCancellation()
                if let coverage, let legs = coverage.assembledLegs {
                    let manual = coverage.inferred.contains(where:\.manual)
                    var source = evidence?.table.source ?? RailEvidence(title:manual ? "本人选定的参考径路" : "自动估算的参考径路",
                        url:"https://github.com/wensimehrp/chinese-railway-gtfs", retrievedOn:"",
                        note:(coverage.inferred.first?.source ?? "") + "。乘车日逐站时刻待补。")
                    if !coverage.inferred.isEmpty {
                        let manual=coverage.inferred.filter(\.manual).count
                        source.note += " \(coverage.inferred.count) 段使用参考轨迹，其中 \(manual) 段由本人选定。里程按地图轨迹估算。"
                    }
                    let metres = legs.reduce(0) { $0 + RailTrackJourney.length($1) }, note = source, parts = coverage.inferred
                    let wholeRideChoice = evidence == nil
                    let section = await Task.detached(priority: .utility) {
                        Section(journey: journey, legs: legs.map(Self.displayLeg), metres: metres, evidence: note,
                                assembled: true, usesWholeRideChoice:wholeRideChoice, eligibleChoices:coverage.eligibleChoices,
                                referenceChoices:coverage.referenceChoices, inferred: parts)
                    }.value
                    result.sections.append(section)
                    continue
                }
                result.missing.append(.init(journey: journey, reason: routeIssue, timetable:evidence, coverage:coverage, coverageIssue:issue))
            }
        }
        try Task.checkCancellation()
        result.mapRides=result.sections.map(MapRide.init)+result.missing.compactMap(MapRide.init)
        return result
    }

    private static func displayLeg(_ points: [Coordinate]) -> [Coordinate] {
        guard points.count > 2, let last = points.last else { return points }
        // Use the same samples when the geometry is traversed in reverse.
        if (points[0].latitude, points[0].longitude) > (last.latitude, last.longitude) {
            return Array(displayLeg(Array(points.reversed())).reversed())
        }
        var kept = [points[0]]
        for point in points.dropFirst().dropLast() where RailTrackJourney.metres(kept[kept.count - 1], point) >= 100 {
            kept.append(point)
        }
        kept.append(last)
        return kept
    }

    struct Stamp: Identifiable {
        let id: String, name: String, detail: String, icon: String
    }
    var stamps: [Stamp] {
        guard !confirmed.isEmpty else { return [] }
        var result = [Stamp(id: "first", name: "初次出发", detail: "第一段已确认的乘车记录", icon: "ticket")]
        for km in [100, 1_000, 10_000] where metres - inferredMetres >= Double(km) * 1000 {
            result.append(Stamp(id: "km/\(km)", name: "\(km) 公里", detail: "累计实乘轨道里程", icon: "ruler"))
        }
        for station in stations {
            result.append(Stamp(id: "station/\(station)", name: station, detail: "实乘上下车站", icon: "tram"))
        }
        return result
    }
}
