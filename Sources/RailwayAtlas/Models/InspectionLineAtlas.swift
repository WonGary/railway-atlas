import Foundation
import RailwayCore

/// Fill holes in the named line atlas only from dated train shapes that agree with
/// the directory's mileage, station positions and order. Keep disjoint parts separate.
actor InspectionLineAtlas {
    static let shared = InspectionLineAtlas()
    struct Drawing: Sendable {
        var parts: [[Coordinate]] = []
        var covered = Set<Int>()
        var supplemented = false
        var ends = LineOverviewReader.Ends()
        func note(for line: InspectionLine) -> String {
            let total = max(0, line.stops.count - 1)
            var text = "已绘 \(covered.count)/\(total) 个相邻站所区间"
            if supplemented { text += "，含同日车次轨迹" }
            return text
        }
    }
    private struct Train: Decodable {
        let number: String, calendar: Int, calls: [Int]
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            number = try row.decode(String.self)
            calendar = try row.decode(Int.self)
            calls = try row.decode([[Int?]].self).compactMap { $0.first ?? nil }
        }
    }
    private struct Boards: Decodable {
        let edition: String, names: [String], trains: [Train], calendars: [[String]]
    }
    private var boards: Boards?

    func drawing(_ line: InspectionLine, report: JourneyInspection?, serviceDay: String?, base: LineOverviewReader.Result, force: Bool = false) async throws -> Drawing {
        let names = line.stops.map(\.name)
        let indices = Dictionary(grouping: names.indices, by: { names[$0] })
        let directory = try? InspectionDirectory.bundled.get()
        func range(_ a: String, _ b: String) -> Range<Int>? {
            guard let ai = indices[a], let bi = indices[b], ai.count == 1, bi.count == 1, ai[0] != bi[0] else { return nil }
            return min(ai[0], bi[0])..<max(ai[0], bi[0])
        }
        var drawing = Drawing(covered:base.covered, ends:base.ends)
        let pinByName=Dictionary(base.pins.map{($0.name,$0.coordinate)},uniquingKeysWith:{first,_ in first})

        func offer(_ from: String, _ to: String, points: [Coordinate], planned: Bool) {
            guard let span = range(from, to), !span.allSatisfy(drawing.covered.contains), points.count > 1,
                  let km1 = line.stops[span.lowerBound].kilometre, let km2 = line.stops[span.upperBound].kilometre else { return }
            if !planned {
                let common = (directory?.atStation[from] ?? []).intersection(directory?.atStation[to] ?? [])
                guard common == [line.title] else { return }
            }
            let expected = Double(abs(km2-km1))*1000
            guard expected > 0, abs(RailTrackJourney.length(points) - expected) <= max(2_500, expected*0.18),
                  Self.orderedAnchors(line: line, span: span, points: points, from: from, to: to, pins:pinByName) else { return }
            drawing.parts.append(points); drawing.covered.formUnion(span); drawing.supplemented = true
            drawing.ends.add(indices[from]![0], indices[to]![0], points)
        }
        for leg in report?.legs ?? [] where leg.drawable {
            let known = leg.planned && leg.viaLines.map(\.title) == [line.title]
            if !leg.planned || known { offer(leg.from, leg.to, points: leg.points, planned: known) }
        }
        if drawing.covered.count == names.count - 1 { return drawing }
        let selectedDate = report?.table.serviceDate ?? serviceDay
        if !force, let checked = base.checkedTrainDay, selectedDate == nil || selectedDate == checked { return drawing }
        if boards == nil { boards = try? InspectionDirectory.read(Boards.self) }
        guard let boards else { return drawing }
        let date = selectedDate ?? boards.edition
        let day = date.replacingOccurrences(of: "-", with: "")
        let calendars = Set(boards.calendars.indices.filter { boards.calendars[$0].contains(day) })
        let stationCodes = Set(boards.names.indices.filter { indices[boards.names[$0]] != nil })
        var choices: [String: Set<Int>] = [:]
        for (i,train) in boards.trains.enumerated() where calendars.contains(train.calendar) {
            if i.isMultiple(of: 64) { try Task.checkCancellation() }
            for (a,b) in zip(train.calls, train.calls.dropFirst()) where stationCodes.contains(a) && stationCodes.contains(b) {
                let from=boards.names[a], to=boards.names[b]
                guard pinByName[from] != nil, pinByName[to] != nil, let span = range(from,to),
                      !span.allSatisfy(drawing.covered.contains),
                      (directory?.atStation[from] ?? []).intersection(directory?.atStation[to] ?? []) == [line.title] else { continue }
                choices[train.number, default: []].formUnion(span)
            }
        }
        if let train = report?.table.train { choices.removeValue(forKey: train) }
        while !choices.isEmpty && drawing.covered.count < names.count - 1 {
            try Task.checkCancellation()
            let ranked = choices.map { ($0.key, $0.value.subtracting(drawing.covered).count) }
            guard let best = ranked.max(by: { $0.1 == $1.1 ? $0.0 > $1.0 : $0.1 < $1.1 }), best.1 > 0 else { break }
            choices.removeValue(forKey: best.0)
            let paths = NationalJourneyPaths.shared
            guard let table = try? await paths.timetable(train: best.0, date: date),
                  let legs = try? await paths.inspectionLegs(table) else { continue }
            for (i, leg) in legs.enumerated() where leg.issue == nil && leg.points.count >= 2 {
                guard zip(leg.points, leg.points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0, $1) <= 32_000 }) else { continue }
                offer(table.stops[i].station, table.stops[i+1].station, points: leg.points, planned: false)
            }
        }
        return drawing
    }

    private static func orderedAnchors(line: InspectionLine, span: Range<Int>, points: [Coordinate],
                                       from: String, to: String, pins: [String:Coordinate]) -> Bool {
        guard let a = pins[from], let b = pins[to],
              let start = points.first, let end = points.last,
              RailTrackJourney.metres(a, start) <= 1_400, RailTrackJourney.metres(b, end) <= 1_400 else { return false }
        var inside = Array(line.stops[(span.lowerBound+1)..<span.upperBound])
        if line.stops[span.lowerBound].name != from { inside.reverse() }
        var cursor = 0.0
        for stop in inside {
            guard let pin = pins[stop.name] else { continue }
            let scale = cos(pin.latitude * .pi / 180), tolerance = 1_400.0 / 111_195
            var nearest = tolerance * tolerance, next: Double?
            for i in Int(cursor)..<(points.count-1) {
                let a = points[i], b = points[i+1]
                let x = (a.longitude-pin.longitude)*scale, y = a.latitude-pin.latitude
                let dx = (b.longitude-a.longitude)*scale, dy = b.latitude-a.latitude
                let norm = dx*dx + dy*dy
                let t = norm == 0 ? 0 : min(1, max(0, -(x*dx+y*dy)/norm))
                let progress = Double(i) + t
                guard progress >= cursor else { continue }
                let d = (x+t*dx)*(x+t*dx) + (y+t*dy)*(y+t*dy)
                if d <= nearest { nearest = d; next = progress }
            }
            guard let next else { return false }
            cursor = next
        }
        return true
    }
}
