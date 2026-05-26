import Foundation
import ASACore

public struct TaskCommandPorts: Sendable {
    public var model: (any TaskModelPort)?
    public var file: (any TaskFilePort)?
    public var evidence: (any TaskEvidencePort)?
    public var web: (any TaskWebPort)?
    public var verification: (any TaskVerificationPort)?
    public var humanSignal: (any TaskHumanSignalPort)?

    public init(
        model: (any TaskModelPort)? = nil,
        file: (any TaskFilePort)? = nil,
        evidence: (any TaskEvidencePort)? = nil,
        web: (any TaskWebPort)? = nil,
        verification: (any TaskVerificationPort)? = nil,
        humanSignal: (any TaskHumanSignalPort)? = nil
    ) {
        self.model = model
        self.file = file
        self.evidence = evidence
        self.web = web
        self.verification = verification
        self.humanSignal = humanSignal
    }
}

public struct TaskCommandInterpreter: Sendable {
    public var planningPolicy: any PlanningPolicy
    public var ports: TaskCommandPorts

    public init(planningPolicy: any PlanningPolicy = DefaultPlanningPolicy(), ports: TaskCommandPorts = TaskCommandPorts()) {
        self.planningPolicy = planningPolicy
        self.ports = ports
    }

    public func interpret(_ command: TaskCommand, state: TaskState) async throws -> [TaskEvent] {
        switch command {
        case .callModel(let command):
            return try await interpretModel(command, state: state)
        case .readFile(let command):
            let file = try require(ports.file, port: .fileSystem)
            return [.fileRead(try await file.read(command))]
        case .writeFile(let command):
            let file = try require(ports.file, port: .fileSystem)
            return [.fileWritten(try await file.write(command))]
        case .editFile(let command):
            let before = try currentSnapshot(path: command.path, state: state, operation: "edit")
            let file = try require(ports.file, port: .fileSystem)
            return [.fileEdited(before: before, after: try await file.edit(command))]
        case .multiEditFile(let command):
            let before = try currentSnapshot(path: command.path, state: state, operation: "multiedit")
            let file = try require(ports.file, port: .fileSystem)
            return [.fileMultiEdited(before: before, after: try await file.multiEdit(command), applied: command.edits.count)]
        case .readEvidence(let command):
            let evidence = try require(ports.evidence, port: .evidence)
            return [.evidenceCollected(source: command.path, items: try await evidence.read(command))]
        case .grepEvidence(let command):
            let evidence = try require(ports.evidence, port: .evidence)
            return [.evidenceCollected(source: "grep:\(command.pattern)", items: try await evidence.grep(command))]
        case .globEvidence(let command):
            let evidence = try require(ports.evidence, port: .evidence)
            return [.evidenceCollected(source: "glob:\(command.pattern)", items: try await evidence.glob(command))]
        case .semanticSearch(let command):
            let evidence = try require(ports.evidence, port: .evidence)
            return [.evidenceCollected(source: "semantic:\(command.query)", items: try await evidence.semanticSearch(command))]
        case .webFetch(let command):
            guard let web = ports.web else {
                return [.failed(Failure(code: "web_fetch_unavailable", message: "web fetch is not configured"))]
            }
            return [.evidenceCollected(source: command.url, items: try await web.fetch(command))]
        case .webSearch(let command):
            guard let web = ports.web else {
                return [.failed(Failure(code: "web_search_unavailable", message: "web search is not configured"))]
            }
            return [.evidenceCollected(source: "web_search:\(command.query)", items: try await web.search(command))]
        case .runChecks(let command):
            if let verification = ports.verification {
                return [.verificationReported(try await verification.run(command, state: state))]
            }
            return [.verificationReported(Verification.runChecks(state: state, suite: command.suite))]
        case .askHuman(let command):
            if let humanSignal = ports.humanSignal {
                try await humanSignal.ask(command)
            }
            return []
        case .waitForSignal(let command):
            if let humanSignal = ports.humanSignal {
                try await humanSignal.wait(command)
            }
            return []
        }
    }

    private func interpretModel(_ command: ModelCommand, state: TaskState) async throws -> [TaskEvent] {
        if command.purpose.trimmedForApplication == "plan" {
            return [.planProposed(try planningPolicy.plan(command.input))]
        }
        let model = try require(ports.model, port: .model)
        switch try await model.complete(command) {
        case .action(let action):
            return [.actionProposed(action)]
        case .finalText(let output):
            return [.executionCompleted(output)]
        }
    }

    private func currentSnapshot(path: String, state: TaskState, operation: String) throws -> FileSnapshot {
        let cleanPath = path.trimmedForApplication
        guard let snapshot = state.context.files.last(where: { $0.path.trimmedForApplication == cleanPath }) else {
            throw Failure(code: "file_snapshot_required", message: "\(operation) requires prior file snapshot for \(cleanPath)")
        }
        return snapshot
    }

    private func require<Port>(_ port: Port?, port kind: TaskPortKind) throws -> Port {
        guard let port else {
            throw Failure(code: "port_unavailable", message: "\(kind.rawValue) port is not configured")
        }
        return port
    }
}
