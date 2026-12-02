import Foundation
import RailwayCore

enum PassportTimetableSearch {
    /// The lookup and the receipt use this identical entry point. Each provider is read-only.
    static func run(_ q: DatedTrainQuery, resources: URL, paths: NationalJourneyPaths, archived: LuluEditionIndex,
                    current: LuluTimetableSnapshot?, saved: [RailTimetable] = []) async throws -> DatedTrainResults {
        var out = DatedTrainResults()
        do { out = try DatedTrainLookup.historical(q, resources: resources) }
        catch { out.notes.append("历史索引：\(error.localizedDescription)") }
        try Task.checkCancellation()
        do {
            for t in try await paths.timetables(for: q) { out.add(.init(t, .calendar)) }
        } catch { out.notes.append("全国 GTFS：\(error.localizedDescription)") }
        try Task.checkCancellation()
        do {
            for h in try await archived.lookup(q, current: current) { out.add(h) }
        } catch { out.notes.append("路路通：\(error.localizedDescription)") }
        try Task.checkCancellation()
        let names = Set(q.codes)
        for t in saved where !names.isDisjoint(with: LuluRouteDatabase.trainNames(t.train)) &&
            q.originDays(for: t.stops).contains(t.serviceDate) {
            // Local imports can represent a planned trip; don't promote them into a dated calendar.
            if !out.hits.contains(where: { $0.table.serviceDate == t.serviceDate && $0.table.stops == t.stops }) {
                out.add(.init(t, .conditional))
            }
        }
        out.sort()
        return out
    }
}
