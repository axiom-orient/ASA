import Foundation
import ASACore

public actor JSONTaskEffectStore: TaskEffectPort {
    private let root: URL
    private let clock: any TaskClockPort
    private let maxAttempts: Int
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(root: URL, clock: any TaskClockPort, maxAttempts: Int = 3) {
        self.root = root
        self.clock = clock
        self.maxAttempts = max(1, maxAttempts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder
        self.decoder = JSONDecoder()
    }

    public func reserve(command: TaskCommand, runID: String, effectID: String) async throws -> TaskEffectRecord {
        let cleanRunID = try Self.requireNonEmpty(runID, field: "run id")
        let key = try Self.requireNonEmpty(command.key, field: "effect key")
        if var existing = try load(runID: cleanRunID, commandKey: key) {
            switch existing.status {
            case .succeeded, .reserved:
                return existing
            case .failed:
                if existing.attempts >= effectiveMaxAttempts(existing) {
                    return existing
                }
                let now = try await clock.now()
                existing.status = .reserved
                existing.output = ""
                existing.failure = nil
                existing.events = []
                existing.attempts += 1
                existing.maxAttempts = effectiveMaxAttempts(existing)
                existing.updatedAt = now
                try save(existing)
                return existing
            }
        }
        let now = try await clock.now()
        var record = command.effectRecord(runID: cleanRunID, id: try Self.requireNonEmpty(effectID, field: "effect id"))
        record.attempts = 1
        record.maxAttempts = maxAttempts
        record.createdAt = now
        record.updatedAt = now
        try save(record)
        return record
    }

    public func succeed(record: TaskEffectRecord, output: String) async throws -> TaskEffectRecord {
        try await succeed(record: record, output: output, events: [])
    }

    public func succeed(record: TaskEffectRecord, output: String, events: [TaskEvent]) async throws -> TaskEffectRecord {
        var next = try normalized(record)
        next.status = .succeeded
        next.output = output
        next.failure = nil
        next.events = events
        next.updatedAt = try await clock.now()
        try save(next)
        return next
    }

    public func fail(record: TaskEffectRecord, failure: Failure) async throws -> TaskEffectRecord {
        var next = try normalized(record)
        next.status = .failed
        next.failure = failure
        next.output = ""
        next.events = []
        next.maxAttempts = effectiveMaxAttempts(next)
        next.updatedAt = try await clock.now()
        try save(next)
        return next
    }

    public func load(runID: String, commandKey: String) throws -> TaskEffectRecord? {
        let path = try pathFor(runID: runID, commandKey: commandKey)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try decoder.decode(TaskEffectRecord.self, from: Data(contentsOf: path))
    }

    public func effectPath(runID: String, commandKey: String) throws -> String {
        try pathFor(runID: runID, commandKey: commandKey).path
    }

    private func normalized(_ record: TaskEffectRecord) throws -> TaskEffectRecord {
        var next = record
        next.runID = try Self.requireNonEmpty(next.runID, field: "run id")
        next.commandKey = try Self.requireNonEmpty(next.commandKey, field: "effect key")
        if next.attempts <= 0 { next.attempts = 1 }
        next.maxAttempts = effectiveMaxAttempts(next)
        if next.createdAt == nil { next.createdAt = next.updatedAt }
        return next
    }

    private func effectiveMaxAttempts(_ record: TaskEffectRecord) -> Int {
        record.maxAttempts > 0 ? record.maxAttempts : maxAttempts
    }

    private func save(_ record: TaskEffectRecord) throws {
        let path = try pathFor(runID: record.runID, commandKey: record.commandKey)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(record).write(to: path, options: .atomic)
    }

    private func pathFor(runID: String, commandKey: String) throws -> URL {
        let cleanRunID = Self.sanitizePathPart(try Self.requireNonEmpty(runID, field: "run id"))
        let cleanKey = try Self.requireNonEmpty(commandKey, field: "effect key")
        return root
            .appendingPathComponent(cleanRunID)
            .appendingPathComponent(Self.fnv1a64Hex(cleanKey) + ".json")
    }

    private static func requireNonEmpty(_ value: String, field: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw Failure(code: "invalid_effect_record", message: "\(field) is required") }
        return trimmed
    }

    public static func sanitizePathPart(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).map { character in
            if character == "/" || character == "\\" { return "_" }
            return character
        }.reduce(into: "") { output, character in output.append(character) }
    }

    public static func fnv1a64Hex(_ value: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }
}
