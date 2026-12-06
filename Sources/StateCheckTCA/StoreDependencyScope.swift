#if TCA
public enum StoreDependencyError: Error, Sendable {
    case trialClosed
}

/// A shared gate for this trial's dependency operations and its isolation declaration.
@MainActor
public final class StoreDependencyScope {
    private var isOpen = true
    private var hasDeclaration = false
    private var outsideGateReason: String?

    internal init() {}

    public func wrap<Input, Output>(
        _ operation: @escaping @MainActor @Sendable (Input) throws -> Output
    ) -> @MainActor @Sendable (Input) throws -> Output {
        { input in
            try self.checkOpen()
            return try operation(input)
        }
    }

    /// Checks the gate on entry and before returning. After suspension, call `checkOpen()`
    /// inside the operation before writing state or invoking a callback.
    public func wrapAsync<Input: Sendable, Output: Sendable>(
        _ operation: @escaping @MainActor @Sendable (Input, StoreDependencyScope) async throws -> Output
    ) -> @Sendable (Input) async throws -> Output {
        { input in try await self.callAsync(input, operation: operation) }
    }

    private func callAsync<Input: Sendable, Output: Sendable>(
        _ input: Input,
        operation: @MainActor @Sendable (Input, StoreDependencyScope) async throws -> Output
    ) async throws -> Output {
        try checkOpen()
        let output = try await operation(input, self)
        try checkOpen()
        return output
    }

    public func checkOpen() throws {
        guard isOpen else { throw StoreDependencyError.trialClosed }
    }

    /// Declares that the trial has no dependency side effects.
    public func declareNoDependencies() {
        if isOpen { hasDeclaration = true }
    }

    /// Declares that all dependency side effects are trial-local and use this gate.
    public func declareAllDependenciesWrapped() {
        if isOpen { hasDeclaration = true }
    }

    public func markIsolationUnconfirmed(reason: String) {
        if isOpen, outsideGateReason == nil { outsideGateReason = reason }
    }

    func close() -> String? {
        isOpen = false
        if let outsideGateReason { return "dependencyOutsideGate: \(outsideGateReason)" }
        return hasDeclaration ? nil : "dependenciesUndeclared"
    }
}
#endif
