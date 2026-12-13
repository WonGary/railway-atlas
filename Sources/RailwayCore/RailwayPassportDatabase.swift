import Foundation
import CSQLite

/// SQLite storage shared by the native Mac and iOS/iPadOS builds.
///
/// The JSON archive remains a portable backup. This database is the managed
/// local copy used for bulk import, inspection and recovery.
public enum RailwayPassportDatabase {
    public static let schemaVersion = 3
    public static let fileExtension = "railwaydb"

    public struct Summary: Equatable, Sendable {
        public let url: URL
        public let journeyCount: Int
        public let updatedAt: String?
        public let schemaVersion: Int

        public init(url: URL, journeyCount: Int, updatedAt: String?, schemaVersion: Int) {
            self.url = url
            self.journeyCount = journeyCount
            self.updatedAt = updatedAt
            self.schemaVersion = schemaVersion
        }
    }

    private static let schema = """
    PRAGMA application_id = 0x52415044;
    PRAGMA user_version = 3;
    CREATE TABLE IF NOT EXISTS atlas_meta (
        key TEXT PRIMARY KEY NOT NULL,
        value TEXT NOT NULL
    ) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS passport_journeys (
        journey_id TEXT PRIMARY KEY NOT NULL,
        service_date TEXT NOT NULL,
        train TEXT NOT NULL,
        origin TEXT NOT NULL,
        destination TEXT NOT NULL,
        departure TEXT NOT NULL,
        status TEXT NOT NULL,
        source TEXT NOT NULL,
        note TEXT NOT NULL,
        timetable_json TEXT,
        updated_at TEXT NOT NULL,
        ticket_json TEXT,
        manual_routes_json TEXT
    ) WITHOUT ROWID;
    CREATE INDEX IF NOT EXISTS idx_passport_journeys_date
        ON passport_journeys(service_date, departure, train);
    """

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    @discardableResult
    public static func replaceJourneys(_ journeys: [RailJourney], at url: URL,
                                       expecting previous: [RailJourney]? = nil) throws -> Summary {
        let archive = RailJourneyArchive(journeys: journeys)
        _ = try RailJourneyArchive.decode(try archive.encode())
        try ensureParentDirectory(for: url)
        // O_EXCL distinguishes a new file from an existing empty, foreign or damaged database.
        var created = false
        do {
            try Data().write(to: url, options: .withoutOverwriting)
            created = true
            try applyPrivatePermissions(to: url)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            // Validate the original inside the write transaction below.
        }
        let database = try open(url, flags: SQLITE_OPEN_READWRITE)
        defer { sqlite3_close(database) }

        let updatedAt = ISO8601DateFormatter().string(from: Date())
        try execute("BEGIN IMMEDIATE", on: database)
        do {
            if created {
                try execute(schema, on: database)
                try writeMeta("format", value: "railway-atlas-passport", on: database)
                try writeMeta("schema_version", value: String(schemaVersion), on: database)
            } else {
                try validateFormat(on: database)
                let current = try readManagedJourneys(on: database)
                if let previous, !sameJourneys(current, previous) {
                    throw DataError.invalid("另一个窗口已修改护照，请重新打开后再保存。")
                }
                if try scalarInt("PRAGMA user_version", on:database) == 1 {
                    try execute("ALTER TABLE passport_journeys ADD COLUMN ticket_json TEXT",on:database)
                    try execute("PRAGMA user_version=2",on:database)
                    try writeMeta("schema_version",value:"2",on:database)
                }
                if try scalarInt("PRAGMA user_version", on:database) == 2 {
                    try execute("ALTER TABLE passport_journeys ADD COLUMN manual_routes_json TEXT", on:database)
                    try execute("PRAGMA user_version=3", on:database)
                    try writeMeta("schema_version", value:"3", on:database)
                }
            }
            try execute("DELETE FROM passport_journeys", on: database)
            let statement = try prepare("""
                INSERT INTO passport_journeys(
                    journey_id,service_date,train,origin,destination,departure,
                    status,source,note,timetable_json,updated_at,ticket_json,manual_routes_json
                ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, on: database)
            defer { sqlite3_finalize(statement) }
            for journey in journeys {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                try bind(journey.id.uuidString, to: statement, index: 1)
                try bind(journey.date, to: statement, index: 2)
                try bind(journey.train, to: statement, index: 3)
                try bind(journey.from, to: statement, index: 4)
                try bind(journey.to, to: statement, index: 5)
                try bind(journey.departure, to: statement, index: 6)
                try bind(journey.status.rawValue, to: statement, index: 7)
                try bind(journey.source, to: statement, index: 8)
                try bind(journey.note, to: statement, index: 9)
                if let timetable = journey.timetable {
                    let data = try JSONEncoder().encode(timetable)
                    try bind(String(decoding: data, as: UTF8.self), to: statement, index: 10)
                } else {
                    sqlite3_bind_null(statement, 10)
                }
                try bind(updatedAt, to: statement, index: 11)
                if let t = journey.ticket {
                    try bind(String(decoding:try JSONEncoder().encode(t),as:UTF8.self),to:statement,index:12)
                }
                if let r = journey.manualRouteChoices {
                    try bind(String(decoding:try JSONEncoder().encode(r),as:UTF8.self),to:statement,index:13)
                }
                guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError(database) }
            }
            try writeMeta("updated_at", value: updatedAt, on: database)
            // Optional metadata, so older v3 readers still see ordinary UUID primary keys.
            // Replace it in the same transaction as the rows; deleting a ride forgets its alias.
            let aliases = journeys.compactMap { $0.legacyWebID == $0.portableID ? $0.legacyWebID : nil }
            if aliases.isEmpty { try execute("DELETE FROM atlas_meta WHERE key='r23_web_ids'", on:database) }
            else { try writeMeta("r23_web_ids", value:String(decoding:try JSONEncoder().encode(aliases.sorted()),as:UTF8.self), on:database) }
            try writeMeta("journey_count", value: String(journeys.count), on: database)
            try execute("COMMIT", on: database)
        } catch {
            _ = try? execute("ROLLBACK", on: database)
            throw error
        }
        return Summary(url: url, journeyCount: journeys.count, updatedAt: updatedAt, schemaVersion: schemaVersion)
    }

    public static func sameJourneys(_ lhs: [RailJourney], _ rhs: [RailJourney]) -> Bool {
        lhs.count == rhs.count && lhs.sorted { $0.id < $1.id } == rhs.sorted { $0.id < $1.id }
    }

    private static func validateFormat(on database: OpaquePointer) throws {
        guard try scalarInt("PRAGMA application_id", on: database) == 0x52415044,
              (1...schemaVersion).contains(try scalarInt("PRAGMA user_version", on: database)),
              try scalarText("SELECT value FROM atlas_meta WHERE key='format'", on: database) == "railway-atlas-passport" else {
            throw DataError.invalid("请选择兼容的铁道漫游护照数据库。")
        }
    }

    public static func readJourneys(at url: URL) throws -> [RailJourney] {
        let database = try open(url, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(database) }
        try validateFormat(on: database)
        return try readManagedJourneys(on: database)
    }

    public static func summary(at url: URL) throws -> Summary {
        let database = try open(url, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(database) }
        try validateFormat(on: database)
        let count = try scalarInt("SELECT COUNT(*) FROM passport_journeys", on: database)
        let updatedAt = try scalarText("SELECT value FROM atlas_meta WHERE key='updated_at'", on: database)
        return Summary(url: url, journeyCount: count, updatedAt: updatedAt,
                       schemaVersion:try scalarInt("PRAGMA user_version",on:database))
    }

    /// Reads a managed database or the ticket archive database produced by the
    /// batch ticket workflow. The latter exposes a passport JSON view.
    public static func importJourneys(at url: URL) throws -> [RailJourney] {
        let database = try open(url, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(database) }

        if try hasObject("passport_journeys", on: database) {
            try validateFormat(on: database)
            return try readManagedJourneys(on: database)
        }
        if try hasObject("passport_archive_v1", on: database) {
            guard let archiveText = try scalarText("SELECT archive_json FROM passport_archive_v1 LIMIT 1", on: database) else {
                throw DataError.invalid("护照数据库没有记录")
            }
            return try decodeArchive(archiveText)
        }
        if try hasObject("passport_review_v1", on: database) {
            return try readReviewRows(on: database)
        }
        throw DataError.invalid("未找到铁路护照数据。这可能是地图缓存数据库，请选择护照数据库或票册数据库。")
    }

    /// Drafts may lack the passenger's destination. Never write them into the validated passport unchanged.
    public static func ticketBookDrafts(at url: URL) throws -> [RailJourney] {
        let database = try open(url, flags: SQLITE_OPEN_READONLY)
        defer { sqlite3_close(database) }
        guard try scalarInt("PRAGMA application_id", on: database) == 0x5241544B,
              try scalarInt("PRAGMA user_version", on: database) == 1 else {
            throw DataError.invalid("请选择纪念票册 SQLite 原件；这里不读地图缓存或普通护照备份。")
        }
        let statement = try prepare("""
            SELECT card_id,service_date,train,origin,destination,departure,source_label,card_code,receipt_status
            FROM card_batch_v1 ORDER BY card_no LIMIT 10001
            """, on: database)
        defer { sqlite3_finalize(statement) }
        var drafts: [RailJourney] = [], ids = Set<UUID>()
        while try nextRow(statement, on: database) {
            guard drafts.count < 10_000, let id = UUID(uuidString: columnText(statement, 0) ?? ""),
                  ids.insert(id).inserted else { throw DataError.invalid("票册标识重复、无效或超过 10000 张。") }
            let source = columnText(statement, 6) ?? "短信回执"
            let note = [source, columnText(statement, 7), columnText(statement, 8)].compactMap { $0 }.joined(separator: " · ")
            drafts.append(RailJourney(id: id, date: columnText(statement, 1) ?? "", train: columnText(statement, 2) ?? "",
                from: columnText(statement, 3) ?? "", to: columnText(statement, 4) ?? "",
                departure: columnText(statement, 5) ?? "", status: .needsReview, source: source, note: note))
        }
        return drafts
    }

    private static func readManagedJourneys(on database: OpaquePointer) throws -> [RailJourney] {
        var aliases: [UUID:String] = [:]
        if let raw = try scalarText("SELECT value FROM atlas_meta WHERE key='r23_web_ids'", on:database) {
            guard raw.utf8.count <= 510_000 else { throw DataError.invalid("旧网页行程编号索引过大") }
            let values = try JSONDecoder().decode([String].self,from:Data(raw.utf8))
            guard values.count <= 10_000 else { throw DataError.invalid("旧网页行程编号过多") }
            for name in values {
                guard let key = RailJourney.legacyUUID(name), aliases.updateValue(name, forKey:key) == nil else {
                    throw DataError.invalid("旧网页行程编号索引无效")
                }
            }
        }
        let version = try scalarInt("PRAGMA user_version",on:database)
        let ticketColumn = version == 1 ? "NULL" : "ticket_json"
        let choicesColumn = version < 3 ? "NULL" : "manual_routes_json"
        let statement = try prepare("""
            SELECT journey_id,service_date,train,origin,destination,departure,
                   status,source,note,timetable_json,\(ticketColumn),\(choicesColumn)
            FROM passport_journeys
            ORDER BY service_date DESC, departure DESC, train DESC
        """, on: database)
        defer { sqlite3_finalize(statement) }
        var result: [RailJourney] = []
        while try nextRow(statement, on: database) {
            guard let id = UUID(uuidString: columnText(statement, 0) ?? ""),
                  let status = RailJourney.Status(rawValue: columnText(statement, 6) ?? "") else {
                throw DataError.invalid("护照数据库含无效的记录标识或状态")
            }
            let timetable: RailTimetable?
            if let raw = columnText(statement, 9) {
                timetable = try JSONDecoder().decode(RailTimetable.self, from: Data(raw.utf8))
            } else {
                timetable = nil
            }
            var journey = RailJourney(
                id: id,
                date: columnText(statement, 1) ?? "",
                train: columnText(statement, 2) ?? "",
                from: columnText(statement, 3) ?? "",
                to: columnText(statement, 4) ?? "",
                departure: columnText(statement, 5) ?? "",
                status: status,
                source: columnText(statement, 7) ?? "",
                note: columnText(statement, 8) ?? "",
                timetable: timetable
            )
            journey.legacyWebID = aliases[id]
            if let raw = columnText(statement,10) {
                journey.ticket = try JSONDecoder().decode(PassportTicket.self,from:Data(raw.utf8))
            }
            if let raw = columnText(statement, 11) {
                journey.manualRouteChoices = try JSONDecoder().decode([String:String].self, from:Data(raw.utf8))
            }
            if let message = journey.validationMessage {
                throw DataError.invalid("护照数据库记录无效：\(message)")
            }
            try journey.timetable?.validate(allowMissingCitation:true)
            result.append(journey)
            guard result.count <= 10_000 else { throw DataError.invalid("护照超过 10000 条记录") }
        }
        guard Set(result.map(\.id)).count == result.count else { throw DataError.invalid("护照含重复标识") }
        return result
    }

    private static func readReviewRows(on database: OpaquePointer) throws -> [RailJourney] {
        let statement = try prepare("""
            SELECT journey_json FROM passport_review_v1 ORDER BY card_no
        """, on: database)
        defer { sqlite3_finalize(statement) }
        var result: [RailJourney] = []
        while try nextRow(statement, on: database) {
            guard let raw = columnText(statement, 0) else {
                throw DataError.invalid("票册数据库有空的护照记录")
            }
            result.append(try decodeJourney(raw))
            guard result.count <= 10_000 else { throw DataError.invalid("票册超过 10000 条候选") }
        }
        return result
    }

    private static func decodeArchive(_ raw: String) throws -> [RailJourney] {
        let archive = try RailJourneyArchive.decode(Data(raw.utf8))
        return archive.journeys
    }

    private static func decodeJourney(_ raw: String) throws -> RailJourney {
        let journey = try JSONDecoder().decode(RailJourney.self, from: Data(raw.utf8))
        if let message = journey.validationMessage {
            throw DataError.invalid("导入的护照记录无效：\(message)")
        }
        try journey.timetable?.validate(allowMissingCitation:true)
        return journey
    }

    private static func ensureParentDirectory(for url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    private static func applyPrivatePermissions(to url: URL) throws {
        #if !os(WASI)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    private static func open(_ url: URL, flags: Int32) throws -> OpaquePointer {
        var database: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &database, flags, nil)
        guard result == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let database { sqlite3_close(database) }
            throw DataError.invalid(message)
        }
        sqlite3_busy_timeout(database, 2_000)
        return database
    }

    private static func execute(_ sql: String, on database: OpaquePointer) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(database, sql, nil, nil, &errorMessage)
        guard result == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(database))
            sqlite3_free(errorMessage)
            throw DataError.invalid(message)
        }
    }

    private static func prepare(_ sql: String, on database: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError(database)
        }
        return statement
    }

    private static func bind(_ value: String, to statement: OpaquePointer?, index: Int32) throws {
        let result = value.withCString {
            sqlite3_bind_text(statement, index, $0, Int32(value.utf8.count), transient)
        }
        guard result == SQLITE_OK else { throw DataError.invalid("数据库写入文本失败") }
    }

    private static func writeMeta(_ key: String, value: String, on database: OpaquePointer) throws {
        let statement = try prepare("""
            INSERT INTO atlas_meta(key,value) VALUES(?,?)
            ON CONFLICT(key) DO UPDATE SET value=excluded.value
        """, on: database)
        defer { sqlite3_finalize(statement) }
        try bind(key, to: statement, index: 1)
        try bind(value, to: statement, index: 2)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError(database) }
    }

    private static func hasObject(_ name: String, on database: OpaquePointer) throws -> Bool {
        let statement = try prepare("""
            SELECT 1 FROM sqlite_master
            WHERE type IN ('table','view') AND name=? LIMIT 1
        """, on: database)
        defer { sqlite3_finalize(statement) }
        try bind(name, to: statement, index: 1)
        return try nextRow(statement, on: database)
    }

    private static func scalarInt(_ sql: String, on database: OpaquePointer) throws -> Int {
        let statement = try prepare(sql, on: database)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw databaseError(database) }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private static func scalarText(_ sql: String, on database: OpaquePointer) throws -> String? {
        let statement = try prepare(sql, on: database)
        defer { sqlite3_finalize(statement) }
        guard try nextRow(statement, on: database) else { return nil }
        return columnText(statement, 0)
    }

    private static func nextRow(_ statement: OpaquePointer, on database: OpaquePointer) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw databaseError(database)
        }
    }

    private static func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let value = sqlite3_column_text(statement, index) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: value, count: Int(sqlite3_column_bytes(statement, index))), as: UTF8.self)
    }

    private static func databaseError(_ database: OpaquePointer) -> DataError {
        .invalid(String(cString: sqlite3_errmsg(database)))
    }
}
