import StateCheckCore

// `Secrets` fixture (DESIGN.md §8.1, T20): secret values appear in an action payload, in the
// state, and in a specification message, so the output policy (§5.3) can be checked for each
// place separately. Every secret is one of `Secrets.secretMarkers`, which tests grep the shared
// output for.
//
// The bug: `reveal` copies the private password into the public `notes`; the invariant
// `secrets.password-not-in-notes` then fails with a message that itself contains the password.
// `reveal` alone leaks the initial password. T20 sets a password and adds a note before revealing
// so there are also secrets in Action payloads.

public struct SecretsState: Sendable, Hashable, Codable {
    /// Never meant to be shown.
    public var password: String
    /// Public text.
    public var notes: [String]

    public init(password: String = "", notes: [String] = []) {
        self.password = password
        self.notes = notes
    }
}

public enum SecretsAction: Sendable, Hashable, Codable {
    /// The payload is secret.
    case setPassword(String)
    /// Appends a public note.
    case note(String)
    /// The buggy system copies the password into the public notes.
    case reveal
}

public enum Secrets {
    public static let secretPassword = "hunter2-SECRET-password"
    public static let secretNote = "SECRET-note-text"
    public static let initialState = SecretsState(password: "initial-SECRET-password")

    /// Strings that must not appear in shared output unless the policy allows them.
    public static let secretMarkers = [secretPassword, secretNote, initialState.password]

    public static let t20Trace: [SecretsAction] = [.setPassword(secretPassword), .note(secretNote), .reveal]

    public static let reducer: @MainActor (inout SecretsState, SecretsAction) throws -> Void = { state, action in
        switch action {
        case let .setPassword(password): state.password = password
        case let .note(text): state.notes.append(text)
        case .reveal: state.notes.append(state.password)
        }
    }

    @MainActor
    public static func makeSystem() -> ReducerSystem<SecretsState, SecretsAction> {
        ReducerSystem(initialState: initialState, reduce: reducer)
    }

    @MainActor
    public static func makeFixedSystem() -> ReducerSystem<SecretsState, SecretsAction> {
        ReducerSystem(initialState: initialState) { state, action in
            guard action != .reveal else { return }
            try reducer(&state, action)
        }
    }

    public static let passwordNotInNotesID: SpecificationID = "secrets.password-not-in-notes"

    public static var specification: Specification<SecretsState, SecretsAction> {
        Specification {
            Invariant(passwordNotInNotesID, evaluate: { state in
                state.notes.contains(state.password)
                    ? .violated(message: "password \(state.password) was found in the public notes")
                    : .satisfied
            })
        }
    }
}
