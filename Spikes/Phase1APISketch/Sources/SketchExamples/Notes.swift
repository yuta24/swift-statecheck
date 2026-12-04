import StateCheckCore

// A feature whose State and Action are NOT Sendable (decision D2, DESIGN.md §3.3).
// Public types get no implicit `Sendable`, and `TitleFormatter` is a plain non-Sendable class.
// This file must type-check in Swift 6 mode: `Gen` captures the non-Sendable state, the codec
// reads a main-actor UI object, and the state codec reads the non-Sendable state.

/// Non-Sendable helper held by the state (immutable after creation, but not marked Sendable).
public final class TitleFormatter {
    public let prefix: String
    public init(prefix: String) { self.prefix = prefix }
    public func format(_ title: String) -> String { prefix + title }
}

public struct Note: Hashable {
    public var id: Int
    public var title: String
}

/// Value semantics for `notes`; `formatter` is a shared immutable reference (allowed by the
/// "snapshot must not share *mutable* references" rule).
public struct NotesState {
    public var notes: [Note] = []
    public var nextID = 1
    public var formatter: TitleFormatter

    public init(formatter: TitleFormatter) { self.formatter = formatter }
}

public enum NotesAction {
    case add(title: String)
    case rename(id: Int, title: String)
    case delete(id: Int)
}

/// A main-actor UI object read by the codec.
@MainActor
public final class NotesCatalog {
    public var knownTitles: [String] = ["inbox", "todo", "ideas"]
    public init() {}
}

@MainActor
public func makeNotesSystem() -> ReducerSystem<NotesState, NotesAction> {
    // A new formatter (dependency) per system, as required of factories (decision D8).
    ReducerSystem(initialState: NotesState(formatter: TitleFormatter(prefix: "# "))) { state, action in
        switch action {
        case let .add(title):
            state.notes.append(Note(id: state.nextID, title: state.formatter.format(title)))
            state.nextID += 1
        case let .rename(id, title):
            if let index = state.notes.firstIndex(where: { $0.id == id }) {
                state.notes[index].title = state.formatter.format(title)
            }
        case let .delete(id):
            state.notes.removeAll { $0.id == id }
        }
    }
}

public let notesSpecification = Specification<NotesState, NotesAction> {
    Invariant("notes.unique-ids") { state in
        Set(state.notes.map(\.id)).count == state.notes.count
    }
    Invariant("notes.titles-formatted") { state in
        state.notes.allSatisfy { $0.title.hasPrefix(state.formatter.prefix) }
    }
    Contract("notes.delete-removes-target", when: { action -> Int? in
        guard case let .delete(id) = action else { return nil }
        return id
    }) { before, id, after in
        after.notes == before.notes.filter { $0.id != id }
    }
}

private let titleCatalog = ["inbox", "todo", "ideas"]

public let notesActions = ActionGenerator<NotesState, NotesAction> {
    ActionKind("add") { _ in
        Gen.element(of: titleCatalog).map { NotesAction.add(title: $0) }
    }
    // The generator closure captures the non-Sendable `state` (and its formatter).
    ActionKind("rename", isEnabled: { !$0.notes.isEmpty }) { state in
        Gen { (source: inout ChoiceSource) throws(GenerationStop) -> NotesAction in
            let index = try source.draw(upTo: UInt64(state.notes.count - 1))
            let title = state.formatter.prefix.isEmpty ? "untitled" : "renamed"
            return .rename(id: state.notes[Int(index)].id, title: title)
        }
    }
    // Non-Sendable elements taken from the state.
    ActionKind("delete", isEnabled: { !$0.notes.isEmpty }) { state in
        Gen.element(of: state.notes).map { NotesAction.delete(id: $0.id) }
    }
}

/// Custom codec that reads a main-actor UI object while encoding and decoding.
@MainActor
public func makeNotesCodec(catalog: NotesCatalog) -> TraceCodec<NotesAction> {
    TraceCodec<NotesAction>(
        encode: { action in
            switch action {
            case let .add(title):
                let known = catalog.knownTitles.contains(title)
                return EncodedAction(name: "add", payload: .object(["title": .string(title), "known": .bool(known)]))
            case let .rename(id, title):
                return EncodedAction(name: "rename", payload: .object(["id": .int(Int64(id)), "title": .string(title)]))
            case let .delete(id):
                return EncodedAction(name: "delete", payload: .object(["id": .int(Int64(id))]))
            }
        },
        decode: { encoded in
            guard case let .object(fields)? = encoded.payload else { throw NotesCodecError.badPayload }
            switch (encoded.name, fields["id"], fields["title"]) {
            case let ("add", _, .string(title)?) where catalog.knownTitles.contains(title):
                return .add(title: title)
            case let ("rename", .int(id)?, .string(title)?):
                return .rename(id: Int(id), title: title)
            case let ("delete", .int(id)?, _):
                return .delete(id: Int(id))
            default:
                throw NotesCodecError.badPayload
            }
        }
    )
}

public enum NotesCodecError: Error {
    case badPayload
}

/// State codec over the non-Sendable state.
public let notesStateCodec = StateCodec<NotesState> { state in
    .array(state.notes.map { .object(["id": .int(Int64($0.id)), "title": .string($0.title)]) })
}

@MainActor
public func exploreNotes() async throws -> ExplorationResult<NotesState, NotesAction> {
    let catalog = NotesCatalog()
    let codec = makeNotesCodec(catalog: catalog)
    let result = try await explore(
        notesSpecification,
        actions: notesActions,
        configuration: .init(seed: 7, runs: 50, maxSteps: 20)
    ) {
        makeNotesSystem()
    }
    // Result documents and traces are built on the main actor; the result itself is not
    // Sendable here (conditional conformance), which is fine because it never leaves the actor.
    _ = try result.document(codec: codec, stateCodec: notesStateCodec)
    if let trace = result.counterexampleTrace {
        let document = try trace.document(codec: codec)
        _ = try Trace(document: document, codec: codec)
    }
    return result
}
