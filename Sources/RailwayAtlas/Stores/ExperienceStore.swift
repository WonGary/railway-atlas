import Foundation
import RailwayCore
import SwiftUI

@MainActor
final class JourneyStore: ObservableObject {
    @Published private(set) var journeys: [RailJourney] = []
    @Published var error: String?
    @Published private(set) var readOnly = false
    @Published private(set) var deleted: RailJourney?
    @Published private(set) var databaseSummary: RailwayPassportDatabase.Summary?
    @Published private(set) var databaseError: String?
    @Published private(set) var archiveForReview: URL?
    private(set) var hasReadableSnapshot = false
    let directory: URL
    private let routeDefaults: UserDefaults
    var file: URL { directory.appendingPathComponent("journeys-v1.json") }
    var databaseFile: URL { directory.appendingPathComponent("railway-atlas-passport.railwaydb") }

    init(directory: URL? = nil, routeDefaults: UserDefaults = .standard) {
        self.routeDefaults = routeDefaults
        let args = CommandLine.arguments
        if let directory { self.directory = directory }
        else if let i = args.firstIndex(of: "--ui-smoke"), args.count > i + 1 {
            self.directory = URL(fileURLWithPath: args[i + 1]).appendingPathComponent("passport")
        } else {
            self.directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("RailwayAtlas/Passport", isDirectory: true)
        }
        let databaseExists = FileManager.default.fileExists(atPath: databaseFile.path)
        var jsonJourneys: [RailJourney]?
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                jsonJourneys = try RailJourneyArchive.decode(readArchiveData()).journeys
                journeys = jsonJourneys ?? []
                hasReadableSnapshot = true
            } catch {
                readOnly = true
                self.error = "JSON 护照无法读取，已保留原文件。\(error.localizedDescription)"
            }
        }
        do {
            try PassportLocalFiles.prepare(self.directory)
            if databaseExists {
                let stored = try RailwayPassportDatabase.readJourneys(at: databaseFile)
                databaseSummary = try RailwayPassportDatabase.summary(at: databaseFile)
                journeys = stored
                hasReadableSnapshot = true
                if let jsonJourneys, !RailwayPassportDatabase.sameJourneys(stored, jsonJourneys) {
                    archiveForReview = file
                }
            } else if !readOnly {
                databaseSummary = try RailwayPassportDatabase.replaceJourneys(journeys, at: databaseFile, expecting: [])
                hasReadableSnapshot = true
            }
        } catch {
            readOnly = true
            databaseError = "护照暂时只读。\(error.localizedDescription)"
        }
        if !readOnly { restoreRouteChoices(journeys) }
    }

    private static let choicePrefix = "passport-map-option/"
    /// Read only choices owned by these journeys. Empty values are explicit removals.
    private func withRouteChoices(_ input: [RailJourney]) -> [RailJourney] {
        var result = input, indices = [UUID:Int]()
        for (i,r) in input.enumerated() { indices[r.id] = i }
        for (key, raw) in routeDefaults.dictionaryRepresentation() where key.hasPrefix(Self.choicePrefix) {
            let tail = key.dropFirst(Self.choicePrefix.count)
            guard let split = tail.firstIndex(of:"/"), let id = UUID(uuidString:String(tail[..<split])),
                  let i = indices[id], let value = raw as? String else { continue }
            let suffix = String(tail[tail.index(after:split)...])
            guard RailJourney.validRouteChoice(suffix, value.isEmpty ? "_" : value) else { continue }
            var choices = result[i].manualRouteChoices ?? [:]
            choices[suffix] = value.isEmpty ? nil : value
            result[i].manualRouteChoices = choices.isEmpty ? nil : choices
        }
        return result
    }

    private func restoreRouteChoices(_ rows: [RailJourney]) {
        for r in rows {
            for (suffix,value) in r.manualRouteChoices ?? [:] where RailJourney.validRouteChoice(suffix,value) {
                let key = Self.choicePrefix + r.id.uuidString + "/" + suffix
                if routeDefaults.object(forKey:key) == nil { routeDefaults.set(value, forKey:key) }
            }
        }
    }

    func archiveData() throws -> Data {
        let data = try RailJourneyArchive(journeys:withRouteChoices(journeys)).encode()
        _ = try RailJourneyArchive.decode(data)
        return data
    }

    var travelled: [RailJourney] { journeys.filter(\.isPersonalTravel) }
    var visitedStations: Int { Set(travelled.flatMap { [$0.from, $0.to] }).count }
    var pendingCount: Int { journeys.filter { $0.status == .needsReview }.count }

    func setPassenger(_ owner: PassportPassenger, ids: Set<UUID>) -> Bool {
        guard !readOnly, !ids.isEmpty, ids.isSubset(of: Set(journeys.map(\.id))) else { return false }
        return commit(journeys.map { original in
            var ride = original
            if ids.contains(ride.id) { ride.setPassenger(owner) }
            return ride
        })
    }

    @discardableResult
    func save(_ journey: RailJourney) -> Bool {
        if let message = journey.validationMessage { error = message; return false }
        var next = journeys
        if let index = next.firstIndex(where: { $0.id == journey.id }) { next[index] = journey }
        else { next.append(journey) }
        return commit(next)
    }

    /// Update only the chosen ticket, preserving edits to unrelated fields.
    func saveFare(_ input: String, for original: RailJourney) -> Bool {
        guard !readOnly else { return false }
        guard let current = journeys.first(where: { $0.id == original.id }),
              current.ticket?.fare == original.ticket?.fare,
              current.ticket?.basis == original.ticket?.basis,
              current.ticket?.fareSource == original.ticket?.fareSource else {
            error = "这张票已变动，请关闭后重新打开。"; return false
        }
        guard let updated = current.applyingFare(input) else { error = PassportFare.inputHint; return false }
        return updated == current || save(updated)
    }

    func saveLedgerRows(_ edits: [(before: RailJourney, after: RailJourney)]) -> Bool {
        guard !readOnly else { return false }
        var next = journeys
        let indices = Dictionary(uniqueKeysWithValues: next.indices.map { (next[$0].id, $0) })
        for (before, after) in edits {
            guard let i = indices[before.id], next[i] == before, after.id == before.id else {
                error = "编辑期间行程已变动，请重新打开连续编辑。"; return false
            }
            if let reason = after.validationMessage { error = reason; return false }
            next[i] = after
        }
        return edits.isEmpty || commit(next)
    }

    /// Apply one fare value to a stable selection in one transaction.
    /// Blank input clears the manually entered fare while preserving the ticket.
    @discardableResult
    func saveFare(_ input: String, ids: Set<UUID>) -> Bool {
        guard !readOnly, !ids.isEmpty else { return false }
        guard ids.isSubset(of: Set(journeys.map(\.id))) else {
            error = "所选行程已经变化，请重新选择。"
            return false
        }
        var changed = false
        var next = journeys
        for index in next.indices where ids.contains(next[index].id) {
            guard let updated = next[index].applyingFare(input) else {
                error = PassportFare.inputHint
                return false
            }
            if updated != next[index] {
                next[index] = updated
                changed = true
            }
        }
        return changed ? commit(next) : true
    }

    @discardableResult
    func importReviewed(_ input: [RailJourney], keepingExisting backupIDs: Set<UUID> = []) -> Bool {
        var ids = Set(journeys.map(\.id))
        let new = input.compactMap { item -> RailJourney? in
            var item = item
            if ids.contains(item.id) {
                if backupIDs.contains(item.id) || item.legacyWebID != nil { return nil }
                item.id = UUID()
            }
            ids.insert(item.id)
            return item
        }
        if new.isEmpty { return !readOnly }
        guard commit(journeys + new) else { return false }
        restoreRouteChoices(new)
        return true
    }

    @discardableResult
    func saveReviewedOwners(_ evidence:[RailJourney],preview:[PassportEvidence.OwnerChange],selected:Set<UUID>) -> Bool {
        guard let selectedRows = PassportEvidence.reviewedOwners(book:journeys,evidence:evidence,preview:preview,selected:selected) else {
            error = "护照或积分明细已变化，请关闭后重新核对。"; return false
        }
        let byID = Dictionary(uniqueKeysWithValues:selectedRows.map{($0.id,$0)})
        return commit(journeys.map{byID[$0.id] ?? $0})
    }

    @discardableResult
    func fillTicketFields(_ evidence: [RailJourney], expecting preview: [RailJourney]) -> Bool {
        let proposals = PassportEvidence.ticketUpdates(book:journeys,evidence:evidence)
        guard !proposals.isEmpty, proposals == preview else {
            error = "护照或 CSV 明细已变化，请重新核对。"; return false
        }
        let byID = Dictionary(uniqueKeysWithValues:proposals.map { ($0.id,$0) })
        return commit(journeys.map { byID[$0.id] ?? $0 })
    }

    /// All selected rows change together or none do. An old selection cannot silently update a different set.
    @discardableResult
    func setStatus(_ status: RailJourney.Status, ids: Set<UUID>) -> Bool {
        guard !readOnly, !ids.isEmpty else { return false }
        guard ids.isSubset(of: Set(journeys.map(\.id))) else {
            error = "所选行程已经变化，请重新选择。"; return false
        }
        guard journeys.contains(where: { ids.contains($0.id) && $0.status != status }) else { return true }
        return commit(journeys.map { original in
            guard ids.contains(original.id) else { return original }
            var ride = original; ride.status = status; return ride
        })
    }

    func remove(_ item: RailJourney) {
        if commit(journeys.filter { $0.id != item.id }) { deleted = item }
    }
    func undoRemoval() {
        guard let deleted, !journeys.contains(where: { $0.id == deleted.id }) else { return }
        if commit(journeys + [deleted]) { self.deleted = nil }
    }

    @discardableResult
    func syncDatabase() -> Bool {
        commit(journeys)
    }

    func databaseData() throws -> Data {
        guard hasReadableSnapshot else { throw DataError.invalid("没有可导出的护照记录副本") }
        // Export the loaded records, also when a damaged original must stay untouched.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let snapshot = temp.appendingPathComponent(databaseFile.lastPathComponent)
        try RailwayPassportDatabase.replaceJourneys(withRouteChoices(journeys), at: snapshot)
        return try Data(contentsOf: snapshot)
    }

    private func readArchiveData() throws -> Data {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 10_000_000 else { throw DataError.invalid("护照文件超过 10 MB") }
        return try Data(contentsOf: file)
    }

    private func commit(_ input: [RailJourney]) -> Bool {
        guard !readOnly else { return false }
        do {
            let sorted = withRouteChoices(input).sorted { ($0.date, $0.departure, $0.train) > ($1.date, $1.departure, $1.train) }
            let data = try RailJourneyArchive(journeys: sorted).encode()
            _ = try RailJourneyArchive.decode(data)
            try PassportLocalFiles.prepare(directory)
            if FileManager.default.fileExists(atPath: file.path) {
                let existing = try readArchiveData()
                let old = try RailJourneyArchive.decode(existing).journeys
                if RailwayPassportDatabase.sameJourneys(old, journeys) {
                    try existing.write(to: directory.appendingPathComponent("journeys-previous.json"), options: .atomic)
                } else if let saved = archiveForReview, saved != file,
                          (try? Data(contentsOf: saved)) == existing {
                    // An earlier attempt already preserved this exact archive.
                } else {
                    let recovery = directory.appendingPathComponent("journeys-recovery-\(UUID().uuidString).json")
                    try existing.write(to: recovery, options: .withoutOverwriting)
                    archiveForReview = recovery
                }
            }
            databaseSummary = try RailwayPassportDatabase.replaceJourneys(sorted, at: databaseFile, expecting: journeys)
            journeys = sorted
            do {
                try data.write(to: file, options: .atomic)
                databaseError = nil
            } catch {
                databaseError = "行程已存入数据库。JSON 备份未写入，可用「同步数据库」重试。\(error.localizedDescription)"
            }
            error = nil
            return true
        } catch { self.error = "未保存：\(error.localizedDescription)"; return false }
    }
}

enum ExperienceTab: String, CaseIterable, Identifiable {
    case passport, postcard, history, simulation, guess
    case blind = "rail-blind", detective = "rail-detective", puzzle = "rail-puzzle", daily = "rail-daily"
    static let games: [Self] = [.blind, .detective, .puzzle, .daily]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .guess: "路网猜城市"
        case .passport: "铁路护照"
        case .postcard: "地图明信片"
        case .history: "铁路时光机"
        case .simulation: "沿线旅行"
        case .blind: "车次盲盒"
        case .detective: "铁路侦探"
        case .puzzle: "站序拼图"
        case .daily: "每日时刻"
        }
    }
    var icon: String {
        switch self {
        case .guess: "point.3.connected.trianglepath.dotted"
        case .passport: "book.closed"
        case .postcard: "ticket"
        case .history: "clock.arrow.circlepath"
        case .simulation: "tram.fill"
        case .blind: "shippingbox"
        case .detective: "magnifyingglass"
        case .puzzle: "puzzlepiece.extension"
        case .daily: "calendar.badge.clock"
        }
    }
    var subtitle: String {
        switch self {
        case .guess: "只凭线形，认出一座城市"
        case .passport: "把散落的车票收成一段旅程"
        case .postcard: "让每次出发，都有一张纪念"
        case .history: "在地图上，看线路随时间逐段生长"
        case .simulation: "按真实时刻表，慢慢走过一程"
        case .blind: "选好上车站，把目的地留到最后一站"
        case .detective: "沿着路形和线索，找出列车的起终点"
        case .puzzle: "把打乱的停站拼回列车经过的顺序"
        case .daily: "读一段真实时刻表，算出今天的答案"
        }
    }
}

@MainActor
final class ExperienceStore: ObservableObject {
    struct CityShape: Identifiable {
        var id: String { city }
        let city: String
        let coordinates: [[Coordinate]]
        let sourceDate: String
        var cached = false
        var silhouette: RailSilhouette { RailSilhouette(coordinates: coordinates) }
    }
    struct Round {
        let id = UUID()
        let answer: String
        let choices: [String]
        let silhouette: RailSilhouette
        let sourceDate: String
    }
    @Published var tab: ExperienceTab = .passport
    @Published private(set) var cities: [CityShape] = []
    @Published var round: Round?
    @Published var guessed: String?
    @Published var roundsAnswered = 0
    @Published var correctAnswers = 0
    @Published var rotatesGuess = false
    @Published var error: String?
    @Published var timetables: [RailTimetable] = []
    @Published var history: [RailHistoryEvent] = []
    @Published var postcardDraft = RailJourney()
    @Published var postcardStyle: PostcardStyle = .stockReceipt
    @Published var postcardCity = "上海"
    @Published var postcardCaption = "山川迢迢，来日方长。"
    @Published var pastedJourneyText = ""
    @Published var includesWorldCache = false { didSet { nextRound() } }
    @Published var quizLoading = false
    @Published var historyRegions: [RailHistoryRegion] = []
    @Published var trackJourneys: [RailTrackJourney] = []
    @Published var selectedTrainID = ""
    let library: TimetableLibraryStore
    private lazy var standaloneActivity = PassportActivityStore(directory: directory.appendingPathComponent("PassportActivity-v1"))
    var passportActivity: PassportActivityStore { map?.passportActivity ?? standaloneActivity }
    lazy var routeRepository = RailJourneyRouteRepository(directory: directory.appendingPathComponent("JourneyRoutes"),
        mapCache: mapCacheDirectory.appendingPathComponent("railways.railcache"))
    weak var map: RailwayMapStore?
    @Published var passportRouteRevision = 0
    private var loaded = false
    let directory: URL
    private var customTrains: [RailTimetable] = []
    private var customHistory: [RailHistoryEvent] = []
    private var archivesReadOnly = false

    static var defaultDirectory: URL {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--ui-smoke"), args.indices.contains(i + 1) {
            return URL(fileURLWithPath: args[i + 1]).appendingPathComponent("experiences")
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RailwayAtlas/Experiences", isDirectory: true)
    }

    init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory
        library = TimetableLibraryStore(directory: self.directory.appendingPathComponent("TimetableLibrary"))
    }
    lazy var historicalPassengerRoutes = HistoricalPassengerRoutes(directory:
        directory.appendingPathComponent("TimetableLibrary/HistoricalQueries",isDirectory:true))

    func load() async {
        guard !loaded else { return }
        loaded = true
        do {
            timetables = try RailExperienceCatalog.timetables()
            history = try RailExperienceCatalog.history()
            historyRegions = try RailHistoricalGeometry.bundled()
            trackJourneys = try RailTrackJourney.bundled()
            do {
                if let data = try readArchive("timetables.json", limit: 5_000_000) {
                    let trains = try RailTimetableArchive.decode(data).timetables
                    let bundled = Set(timetables.map(\.id))
                    guard !trains.contains(where: { bundled.contains($0.id) }) else {
                        throw DataError.invalid("保存的车次标识与随附时刻重复")
                    }
                    customTrains = trains; timetables += trains
                }
                if let data = try readArchive("history.json", limit: 2_000_000) {
                    let events = try RailHistoryArchive.decode(data).events
                    let bundled = Set(history.map(\.id))
                    guard !events.contains(where: { bundled.contains($0.id) }) else {
                        throw DataError.invalid("保存的历史节点标识重复")
                    }
                    customHistory = events; history += events
                    history.sort { $0.date < $1.date }
                }
            } catch {
                archivesReadOnly = true
                self.error = "自定义资料暂时只读，原文件已保留：\(error.localizedDescription)"
            }
            let snapshot = try await NationalMetroRepository(directory: mapCacheDirectory.appendingPathComponent("MetroOverview")).load()
            let groups = Dictionary(grouping: snapshot.lines, by: { $0.tags["atlas:overviewCity"] ?? "" })
            cities = groups.keys.filter { !["", "未归档", "氢淞号"].contains($0) }.sorted().compactMap { city in
                let lines = groups[city] ?? []
                let coordinates = lines.filter {
                    !["construction", "proposed", "abandoned", "disused"].contains($0.tags["railway"] ?? "")
                }
                    .map(\.coordinates)
                guard !coordinates.isEmpty else { return nil }
                return CityShape(city: city, coordinates: coordinates, sourceDate: snapshot.sourceDate ?? "日期未注明")
            }
            await refreshCachedCities()
            nextRound()
        } catch { self.error = error.localizedDescription }
    }

    func nextRound() {
        let pool = cities.filter { includesWorldCache || !$0.cached }
        guard pool.count >= 4, let city = pool.filter({ $0.city != round?.answer }).randomElement() else { return }
        let choices = ([city.city] + pool.filter { $0.city != city.city }.shuffled().prefix(3).map(\.city)).shuffled()
        round = Round(answer: city.city, choices: choices,
                      silhouette: RailSilhouette(coordinates: city.coordinates,
                                                rotation: rotatesGuess ? Double.random(in: 0..<2 * .pi) : 0),
                      sourceDate: city.sourceDate)
        guessed = nil
    }
    func answer(_ city: String) {
        guard guessed == nil, let round else { return }
        guessed = city; roundsAnswered += 1
        if city == round.answer { correctAnswers += 1 }
    }
    func makePostcard(_ journey: RailJourney) {
        postcardDraft = journey; tab = .postcard
    }

    @Published var postcardBatch: [RailJourney] = []
    @Published var postcardBatchIndex = 0
    var batchNumbers: [UUID: PostcardBatchNumbers] = [:]

    /// 从多选行程进入批量明信片；逐张核对、收藏，不一次生成无法检查的图片。
    func makePostcards(_ journeys: [RailJourney]) {
        guard !journeys.isEmpty else { return }
        batchNumbers.removeAll()
        postcardBatch = journeys
        postcardBatchIndex = 0
        postcardDraft = journeys[0]
        tab = .postcard
    }
    func stepPostcardBatch(_ delta: Int) {
        guard !postcardBatch.isEmpty else { return }
        postcardBatchIndex = min(max(0, postcardBatchIndex + delta), postcardBatch.count - 1)
        postcardDraft = postcardBatch[postcardBatchIndex]
    }
    func removeCurrentPostcardFromBatch() {
        guard postcardBatch.indices.contains(postcardBatchIndex) else { return }
        postcardBatch.remove(at: postcardBatchIndex)
        guard !postcardBatch.isEmpty else { clearPostcardBatch(); return }
        postcardBatchIndex = min(postcardBatchIndex, postcardBatch.count - 1)
        postcardDraft = postcardBatch[postcardBatchIndex]
    }
    func clearPostcardBatch() {
        batchNumbers.removeAll()
        postcardBatch = []; postcardBatchIndex = 0
    }

    var mapCacheDirectory: URL {
        if CommandLine.arguments.contains("--ui-smoke"), let i = CommandLine.arguments.firstIndex(of: "--route-cache-directory"),
           CommandLine.arguments.count > i + 1 { return URL(fileURLWithPath: CommandLine.arguments[i + 1]) }
        if CommandLine.arguments.contains("--ui-smoke") { return directory.appendingPathComponent("empty-map-cache") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RailwayAtlas/Online")
    }
    func refreshCachedCities() async {
        guard !quizLoading else { return }
        quizLoading = true
        defer { quizLoading = false }
        let url = mapCacheDirectory.appendingPathComponent("railways.railcache")
        do {
            let features = try await Task.detached { try RailExperienceCache.read(url) }.value
            var new: [CityShape] = []
            let national = Set(cities.filter { !$0.cached }.map(\.city))
            for city in DiscoveryCatalog.cities where !national.contains(city.name) {
                // Bounded regional slices are explicitly described as cached
                // fragments; no reverse-geocoding or network call during quiz.
                let lines = features.lines.filter { line in
                    line.isUrbanTransit && line.coordinates.allSatisfy {
                        RailTrackJourney.metres($0, city.coordinate) < 45_000
                    }
                }
                guard Set(lines.flatMap { ($0.routes ?? []).map(\.visibilityKey) }).count >= 2,
                      lines.reduce(0, { $0 + $1.coordinates.count }) >= 30 else { continue }
                new.append(CityShape(city: city.name, coordinates: lines.map(\.coordinates),
                                     sourceDate: "缓存片段 · " + (lines.compactMap { $0.tags["atlas:cacheDate"] }.max() ?? "日期未知"),
                                     cached: true))
            }
            cities = cities.filter { !$0.cached } + new
        } catch { self.error = "缓存题库未更新，已保留全国题库：\(error.localizedDescription)" }
    }
    func historyForCurrentMap() async -> RailHistoryRegion? {
        guard let map else { return nil }
        let bounds = map.viewportBounds, url = mapCacheDirectory.appendingPathComponent("railways.railcache")
        do {
            let cached = try await Task.detached { try RailExperienceCache.read(url, bounds: bounds) }.value
            let lines = (cached.lines + map.activeLines).filter {
                $0.tags["atlas:nationalOverview"] != "yes"
                    && $0.coordinates.contains(where: bounds.contains)
            }
            var seen = Set<String>()
            let segments = lines.compactMap { line -> RailDatedSegment? in
                let id = line.tags["atlas:osm"] ?? line.id
                guard id.hasPrefix("way/"), seen.insert(id).inserted else { return nil }
                return RailDatedSegment.from(line)
            }
            guard segments.contains(where: { $0.opened != nil }) else {
                error = "当前范围暂无带区段开通日期的缓存。可先选择已提供日期的地区。"
                return nil
            }
            let region = RailHistoryRegion(id: "current-viewport", title: "当前地图区域", segments: segments)
            historyRegions.removeAll { $0.id == region.id }; historyRegions.append(region)
            return region
        } catch { self.error = error.localizedDescription; return nil }
    }

    func addTimetables(_ items: [RailTimetable]) throws {
        guard !archivesReadOnly else { throw DataError.invalid("资料文件只读，请先检查原文件") }
        let existing = Set(timetables.map(\.id))
        guard items.allSatisfy({ !existing.contains($0.id) }) else { throw DataError.invalid("车次快照标识重复；请使用新的标识") }
        let all = customTrains + items
        let data = try JSONEncoder().encode(RailTimetableArchive(timetables: all))
        _ = try RailTimetableArchive.decode(data)
        try saveArchive(data, name: "timetables.json")
        customTrains = all; timetables += items
    }

    func addHistory(_ items: [RailHistoryEvent]) throws {
        guard !archivesReadOnly else { throw DataError.invalid("资料文件只读，请先检查原文件") }
        let existing = Set(history.map(\.id))
        guard items.allSatisfy({ !existing.contains($0.id) }) else { throw DataError.invalid("历史节点标识重复；请使用新的标识") }
        let all = customHistory + items
        let data = try JSONEncoder().encode(RailHistoryArchive(events: all))
        _ = try RailHistoryArchive.decode(data)
        try saveArchive(data, name: "history.json")
        customHistory = all; history += items
        history.sort { $0.date < $1.date }
    }
    private func readArchive(_ name: String, limit: Int) throws -> Data? {
        let file = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= limit else {
            throw DataError.invalid("自定义资料文件过大")
        }
        return try Data(contentsOf: file)
    }
    private func saveArchive(_ data: Data, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) {
            try Data(contentsOf: file).write(to: directory.appendingPathComponent(name + ".previous"), options: .atomic)
        }
        try data.write(to: file, options: .atomic)
    }
}
