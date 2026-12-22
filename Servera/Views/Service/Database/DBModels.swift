import Foundation

// The database browser's and the backups' API answers (ADR 0026, 0027, 0032, 0047), named as the
// OpenAPI document names them. Optionals wherever a field is not always sent.

/// What a service can do as a database: GET /services/{id}, its `database`.
struct DBSupport: Decodable, Sendable, Equatable {
    /// What the database speaks: postgres, mysql (MariaDB too), redis (Valkey too) or mongo.
    let engine: String
    let importFromUrl: Bool?
    let pointInTimeRecovery: Bool?
}

/// GET /services/{id}: only what the database screens need from it.
struct DBServiceInfo: Decodable, Sendable {
    let id: UUID
    let name: String
    let template: String?
    let database: DBSupport?
}

// MARK: - Tables and rows (Postgres, MySQL, MariaDB)

/// A table or view (or, for MongoDB, a collection: schema is its database).
struct DBTable: Decodable, Sendable, Hashable, Identifiable {
    let schema: String
    let name: String
    let kind: String
    let estimate: Int64
    let bytes: Int64
    let hasPk: Bool

    var id: String { "\(schema).\(name)" }
}

struct DBColumn: Decodable, Sendable, Hashable {
    let name: String
    let type: String?
    let nullable: Bool?
    let `default`: String?
    let pk: Bool?
    let generated: Bool?
}

/// GET /services/{id}/database/rows: a page of a table, values as text, long ones cut.
struct DBRowsPage: Decodable, Sendable {
    let columns: [DBColumn]
    let rows: [[String?]]
    let cut: [[Int]]?
    let total: Int64
    let exact: Bool

    /// The cells shortened to 2,000 characters, as "row:column".
    var cutCells: Set<String> { Set((cut ?? []).compactMap { $0.count == 2 ? "\($0[0]):\($0[1])" : nil }) }
}

/// A condition on a column, as the rows endpoint reads it.
struct DBFilter: Codable, Sendable, Hashable {
    let c: String
    let op: String
    let v: String?

    static let ops: [(op: String, label: String, value: Bool)] = [
        ("contains", "contains", true), ("eq", "is", true), ("neq", "is not", true), ("gt", "greater than", true),
        ("lt", "less than", true), ("null", "is NULL", false), ("notnull", "is not NULL", false),
    ]

    var label: String { Self.ops.first { $0.op == op }?.label ?? op }
    var takesValue: Bool { Self.ops.first { $0.op == op }?.value ?? true }
}

/// A staged change to a row: an update or delete by its key, or a new row.
struct DBRowChange: Encodable, Sendable, Equatable {
    let op: String
    var key: [String: String]?
    var values: [String: String?]?
}

struct DBApplied: Decodable, Sendable { let applied: Int }

// MARK: - Query

/// POST /services/{id}/database/query: a SQL result set.
struct DBResultSet: Decodable, Sendable {
    let columns: [String]
    let rows: [[String?]]
    let cut: [[Int]]?
    let truncated: Bool?
    let status: String?
}

// MARK: - Redis

/// A key or value: its text, or what kind of bytes it holds.
struct DBRedisValue: Decodable, Sendable, Hashable {
    let kind: String
    let bytes: Int
    let text: String?
    let mime: String?
    let base64: String?
}

struct DBRedisKey: Decodable, Sendable, Hashable, Identifiable {
    let key: DBRedisValue
    let hex: String
    let type: String
    let ttl: Int64
    let size: Int64
    let preview: DBRedisValue

    var id: String { hex }
}

struct DBRedisKeys: Decodable, Sendable {
    let cursor: String
    let total: Int64
    let keys: [DBRedisKey]
}

struct DBRedisKeyDetail: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let id: String
        let fields: [[DBRedisValue]]?
    }
    let type: String
    let ttl: Int64
    let size: Int64
    let memory: Int64
    let partial: Bool
    let value: DBRedisValue?
    let fields: [[DBRedisValue]]?
    let items: [DBRedisValue]?
    let entries: [Entry]?
}

// MARK: - Health

struct DBFinding: Decodable, Sendable, Hashable {
    let level: String
    let title: String
    let detail: String?
    let action: String?
    /// Where it is mended or looked at: indexes, slow-log, or a pane of the service's Settings.
    let place: String?
}

struct DBPGHealth: Decodable, Sendable {
    struct Connections: Decodable, Sendable { let total: Int; let active: Int; let idle: Int }
    struct Cache: Decodable, Sendable { let hit: Int64; let read: Int64; let commits: Int64; let rollbacks: Int64 }
    struct Statement: Decodable, Sendable { let query: String; let calls: Int64; let totalMs: Double; let meanMs: Double }
    struct Table: Decodable, Sendable {
        let schema: String
        let name: String
        let rows: Int64
        let dead: Int64
        let dataBytes: Int64
        let indexBytes: Int64
        let lastVacuum: String?
    }
    struct Index: Decodable, Sendable { let schema: String; let name: String; let table: String; let bytes: Int64 }
    let version: String
    let startedAt: String
    let database: String
    let databaseBytes: Int64
    let maxConnections: Int
    let connections: Connections
    let cache: Cache
    let tables: [Table]
    let unusedIndexes: [Index]?
    let statements: [Statement]?
    let findings: [DBFinding]?
}

struct DBRedisHealth: Decodable, Sendable {
    let info: [String: [String: String]]
    let findings: [DBFinding]?
}

/// MySQL, MariaDB and MongoDB health: the server's numbers and its largest tables or collections.
struct DBEngineHealth: Decodable, Sendable {
    struct Connections: Decodable, Sendable { let current: Int64; let max: Int64 }
    struct Number: Decodable, Sendable { let label: String; let value: String; let hint: String? }
    struct Object: Decodable, Sendable {
        let schema: String
        let name: String
        let rows: Int64
        let bytes: Int64
        let indexBytes: Int64
        let hasPk: Bool
    }
    let engine: String
    let version: String
    let uptimeSeconds: Int64
    let sizeBytes: Int64
    let connections: Connections
    let numbers: [Number]
    let objects: [Object]
    let findings: [DBFinding]?
}

/// GET /services/{id}/database/health: one of three shapes, told apart by their fields.
enum DBHealth: Decodable, Sendable {
    case postgres(DBPGHealth)
    case redis(DBRedisHealth)
    case engine(DBEngineHealth)

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        if keys.contains(Key(stringValue: "cache")) {
            self = .postgres(try DBPGHealth(from: decoder))
        } else if keys.contains(Key(stringValue: "info")) {
            self = .redis(try DBRedisHealth(from: decoder))
        } else {
            self = .engine(try DBEngineHealth(from: decoder))
        }
    }

    var findings: [DBFinding] {
        switch self {
        case .postgres(let h): h.findings ?? []
        case .redis(let h): h.findings ?? []
        case .engine(let h): h.findings ?? []
        }
    }
}

/// POST /services/{id}/database/actions and /extensions: what was done, and whether it waits for a deploy.
struct DBActionResult: Decodable, Sendable {
    let pendingDeploy: Bool
    let message: String
}

// MARK: - Settings

/// How long the release a database runs is supported, from the version catalog (ADR 0029).
struct DBSupportWindow: Decodable, Sendable {
    let cycle: String
    let state: String
    let eol: String?
}

struct DBRebuild: Decodable, Sendable {
    struct Doc: Decodable, Sendable {
        let fromMajor: String
        let fromVersion: String?
        let toMajor: String
        let sizeBytes: Int64
        let tables: Int
        let rows: Int64
    }
    let id: String?
    let status: String
    let step: String
    let detail: String
    let doc: Doc
    let switchedAt: Date?
    let finishedAt: Date?
}

struct DBPGVersion: Decodable, Sendable {
    let major: String
    let version: String
    let image: String
    let serveraImage: Bool
    let collation: String
    let codePoint: Bool
    let keepLocale: String
    let sizeBytes: Int64
    let freeBytes: Int64
    let needBytes: Int64
    let targets: [String]
    let updateImage: String
    let rebuild: DBRebuild?
    let support: DBSupportWindow?
}

struct DBRedisVersion: Decodable, Sendable {
    let server: String
    let version: String
    let image: String?
    let modules: [String]
    let updateImage: String
    let support: DBSupportWindow?
}

struct DBMySQLVersion: Decodable, Sendable {
    let flavor: String
    let version: String
    let image: String?
    let upgrades: [String]
    let support: DBSupportWindow?
}

struct DBStandby: Decodable, Sendable {
    struct Voter: Decodable, Sendable, Hashable {
        let nodeId: String
        let name: String
        let online: Bool
        let voting: Bool
        let reason: String?
    }
    struct Takeover: Decodable, Sendable {
        let automatic: Bool
        let available: Bool
        let fresh: Bool
        let mode: String?
        let reason: String?
        let readAt: Date?
        let fenced: [String]?
        let voters: [Voter]
    }
    struct Previous: Decodable, Sendable, Hashable { let name: String; let node: String; let docker: String }
    struct Named: Decodable, Sendable { let id: UUID?; let name: String }
    let state: String
    let lagBytes: Int64
    let node: String?
    let primaryNode: String?
    let canAdd: Bool
    let reason: String?
    let primaryLost: Bool
    let previous: [Previous]
    let standby: Named?
    let sync: String?
    let takeover: Takeover?
}

struct DBExtension: Decodable, Sendable, Hashable, Identifiable {
    let name: String
    let version: String
    let installed: String?
    let comment: String?
    let category: String
    let preload: Bool
    let declared: Bool

    var id: String { name }
}

struct DBPasswordRotation: Decodable, Sendable {
    let status: String
    let steps: [String]?
    let error: String?
    let startedAt: Date
    let finishedAt: Date?
}

// MARK: - Backups

struct DBBackup: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let kind: String
    let trigger: String
    let status: String
    let statusDetail: String
    let sizeBytes: Int64
    let createdAt: Date
    let offsiteStatus: String
    let offsiteDetail: String
    let offsiteAt: Date?

    var busy: Bool { status == "running" || status == "pending" }
}

struct DBRecovery: Decodable, Sendable {
    struct WAL: Decodable, Sendable {
        let archiveBytes: Int64?
        let lastError: String?
        let lastShippedAt: Date?
    }
    struct Binlog: Decodable, Sendable {
        let enabled: Bool
        let error: String?
        let shippedAt: Date?
    }
    let pitr: Bool
    let offsite: Bool
    let pitrSetting: Bool?
    let pitrDays: Int?
    let archiving: Bool?
    let earliest: Date?
    let walShipping: WAL?
    let binlog: Binlog?
}

struct DBDrill: Decodable, Sendable {
    let id: UUID
    let status: String
    let detail: String
    let startedAt: Date
}
