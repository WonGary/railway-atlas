import Foundation
import RailwayCore

enum PassportTimetableSearch {
    /// The lookup and the receipt use this identical entry point. Each provider is read-only.
    static func run(_ q: DatedTrainQuery, resources: URL, paths: NationalJourneyPaths, archived: LuluEditionIndex,
                    current: LuluTimetableSnapshot?, saved: [RailTimetable] = [], history: HistoricalPassengerRoutes? = nil,
                    crtransfer: CRTransferLibrary? = nil) async throws -> DatedTrainResults {
        var out = DatedTrainResults()
        do { out = try DatedTrainLookup.historical(q, resources: resources) }
        catch { out.notes.append("历史索引：\(error.localizedDescription)") }
        do { for hit in try DatedTrainLookup.publishedReferences(q,resources:resources) {out.add(hit)} }
        catch {out.notes.append("文献样本：\(error.localizedDescription)")}
        do { for hit in try DatedTrainLookup.publishedCalendar(q,resources:resources) where !out.hits.contains(where:{
            $0.kind == .calendar && $0.table.train == hit.table.train && $0.table.serviceDate == hit.table.serviceDate && $0.table.stops == hit.table.stops
        }) {out.add(hit)} }
        catch {out.notes.append("公开时刻档案：\(error.localizedDescription)")}
        try Task.checkCancellation()
        if let history {
            do {
                for h in try await history.cachedTimetables(for: q) {
                    let sameTable = out.hits.contains { other in
                        other.table.source.url == h.table.source.url && other.table.serviceDate == h.table.serviceDate &&
                            other.table.stops.elementsEqual(h.table.stops, by: { $0.sameCall(as: $1) })
                    }
                    if !sameTable { out.add(h) }
                }
            } catch { out.notes.append("本机调图：\(error.localizedDescription)") }
            try Task.checkCancellation()
        }
        do {
            for t in try await paths.timetables(for: q) where !out.hits.contains(where:{
                $0.kind == .calendar && $0.table.train == t.train && $0.table.serviceDate == t.serviceDate && $0.table.stops == t.stops
            }) { out.add(.init(t, .calendar)) }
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
        if let crtransfer {
            do {
                for h in try await crtransfer.references(q) where !out.hits.contains(where: {
                    $0.kind == .reference && $0.table.serviceDate == h.table.serviceDate && $0.table.train == h.table.train &&
                        $0.table.stops.elementsEqual(h.table.stops, by: { $0.sameCall(as: $1) })
                }) {
                    out.add(h)
                    let dated = out.hits.filter { $0.kind == .calendar }
                    if !dated.isEmpty && !dated.contains(where: {
                        $0.table.stops.first?.stationKey == h.table.stops.first?.stationKey && $0.table.stops.last?.stationKey == h.table.stops.last?.stationKey
                    }) { out.notes.append("\(h.table.source.title) 的起终点与当日排图不同，请分开核对。") }
                }
            } catch { out.notes.append("CRTransfer：\(error.localizedDescription)") }
        }
        out.sort()
        return out
    }
}
