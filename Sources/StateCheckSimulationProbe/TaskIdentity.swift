@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
@MainActor
public func currentTaskMatchesItself() async -> Bool {
    await withUnsafeCurrentTask { owner in
        guard let owner else { return false }
        return await checkTaskIdentity {
            withUnsafeCurrentTask { $0 == owner }
        }
    }
}

@MainActor
private func checkTaskIdentity(_ matchesOwner: @MainActor () -> Bool) async -> Bool {
    await Task.yield()
    return matchesOwner()
}
