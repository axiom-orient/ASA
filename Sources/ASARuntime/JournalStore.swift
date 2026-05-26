import Foundation
import ASACore

public struct TaskJournalRecord: Codable, Sendable, Equatable {
    public var runID: String
    public var seq: UInt64
    public var event: TaskEvent
    public var state: TaskState
    public var commands: [TaskCommand]
    public var causationID: String
    public var createdAt: TaskInstant

    public init(runID: String, seq: UInt64, event: TaskEvent, state: TaskState, commands: [TaskCommand] = [], causationID: String = "", createdAt: TaskInstant) {
        self.runID = runID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.seq = seq
        self.event = event
        self.state = state
        self.commands = commands
        self.causationID = causationID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case seq
        case event
        case state
        case commands
        case causationID = "causation_id"
        case createdAt = "created_at"
    }
}

public struct TaskJournalSnapshot: Codable, Sendable, Equatable {
    public var runID: String
    public var seq: UInt64
    public var state: TaskState
    public var createdAt: TaskInstant

    public init(runID: String, seq: UInt64, state: TaskState, createdAt: TaskInstant) {
        self.runID = runID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.seq = seq
        self.state = state
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case seq
        case state
        case createdAt = "created_at"
    }
}

public actor JSONLTaskJournalStore: TaskJournalPort {
    private let root: URL
    private let clock: any TaskClockPort
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(root: URL, clock: any TaskClockPort) {
        self.root = root
        self.clock = clock
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder
        self.decoder = JSONDecoder()
    }

    public func append(runID: String, event: TaskEvent, state: TaskState, commands: [TaskCommand]) async throws {
        let cleanRunID = try Self.requireRunID(runID)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let record = TaskJournalRecord(
            runID: cleanRunID,
            seq: try nextSeq(runID: cleanRunID),
            event: event,
            state: TaskReducer.ensureStateStartInput(state),
            commands: commands,
            causationID: commands.first?.key ?? "",
            createdAt: try await clock.now()
        )
        let path = journalURL(runID: cleanRunID)
        if !FileManager.default.fileExists(atPath: path.path) {
            guard FileManager.default.createFile(atPath: path.path, contents: nil) else {
                throw Failure(code: "journal_create_failed", message: "could not create journal file")
            }
        }
        let handle = try FileHandle(forWritingTo: path)
        defer { handle.closeFile() }
        handle.seekToEndOfFile()
        handle.write(try encoder.encode(record))
        handle.write(Data("\n".utf8))
    }

    public func loadEvents(runID: String) async throws -> [TaskEvent] {
        try loadRecords(runID: runID).map(\.event)
    }

    public func loadRecords(runID: String, afterSeq: UInt64 = 0) throws -> [TaskJournalRecord] {
        let cleanRunID = try Self.requireRunID(runID)
        let path = journalURL(runID: cleanRunID)
        guard FileManager.default.fileExists(atPath: path.path) else { return [] }
        let body = try String(contentsOf: path, encoding: .utf8)
        var output: [TaskJournalRecord] = []
        for line in body.split(whereSeparator: { $0.isNewline }) {
            let trimmed = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let record = try decoder.decode(TaskJournalRecord.self, from: Data(trimmed.utf8))
            if record.seq > afterSeq {
                output.append(record)
            }
        }
        return output
    }

    public func lastSeq(runID: String) throws -> UInt64 {
        let cleanRunID = try Self.requireRunID(runID)
        let recordSeq = try loadRecords(runID: cleanRunID).map(\.seq).max() ?? 0
        let snapshotSeq = try loadSnapshot(runID: cleanRunID)?.seq ?? 0
        return max(recordSeq, snapshotSeq)
    }

    public func saveSnapshot(runID: String, seq: UInt64, state: TaskState, retainRecentRecords: Int = 8) async throws {
        let cleanRunID = try Self.requireRunID(runID)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let snapshot = TaskJournalSnapshot(
            runID: cleanRunID,
            seq: seq,
            state: TaskReducer.ensureStateStartInput(state),
            createdAt: try await clock.now()
        )
        try encoder.encode(snapshot).write(to: snapshotURL(runID: cleanRunID), options: .atomic)
        try retainTail(runID: cleanRunID, count: retainRecentRecords)
    }

    public func loadSnapshot(runID: String) throws -> TaskJournalSnapshot? {
        let cleanRunID = try Self.requireRunID(runID)
        let path = snapshotURL(runID: cleanRunID)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try decoder.decode(TaskJournalSnapshot.self, from: Data(contentsOf: path))
    }

    public func replayState(runID: String) async throws -> TaskState {
        let cleanRunID = try Self.requireRunID(runID)
        let snapshot = try loadSnapshot(runID: cleanRunID)
        let base = snapshot?.state ?? TaskState()
        let events = try loadRecords(runID: cleanRunID, afterSeq: snapshot?.seq ?? 0).map(\.event)
        return try TaskReducer.replay(from: base, events)
    }

    public func journalPath(runID: String) async throws -> String {
        try journalURL(runID: Self.requireRunID(runID)).path
    }

    public func snapshotPath(runID: String) throws -> String {
        try snapshotURL(runID: Self.requireRunID(runID)).path
    }

    private func nextSeq(runID: String) throws -> UInt64 {
        try lastSeq(runID: runID) + 1
    }

    private func retainTail(runID: String, count: Int) throws {
        let path = journalURL(runID: runID)
        guard count > 0, FileManager.default.fileExists(atPath: path.path) else {
            if count <= 0, FileManager.default.fileExists(atPath: path.path) {
                try FileManager.default.removeItem(at: path)
            }
            return
        }
        let retained = Array(try loadRecords(runID: runID).suffix(count))
        if retained.isEmpty {
            try FileManager.default.removeItem(at: path)
            return
        }
        let lines = try retained.map { record in
            String(data: try encoder.encode(record), encoding: .utf8) ?? ""
        }
        try (lines.joined(separator: "\n") + "\n").write(to: path, atomically: true, encoding: .utf8)
    }

    private func journalURL(runID: String) -> URL {
        root.appendingPathComponent(Self.sanitizeRunID(runID) + ".jsonl")
    }

    private func snapshotURL(runID: String) -> URL {
        root.appendingPathComponent(Self.sanitizeRunID(runID) + ".snapshot.json")
    }

    private static func requireRunID(_ runID: String) throws -> String {
        let value = runID.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { throw Failure(code: "invalid_run_id", message: "run id is required") }
        return value
    }

    public static func sanitizeRunID(_ runID: String) -> String {
        runID.trimmingCharacters(in: .whitespacesAndNewlines).map { character in
            if character == "/" || character == "\\" { return "_" }
            return character
        }.reduce(into: "") { output, character in output.append(character) }
    }
}
