import StateCheckCore
import StateCheckFixtures

// T4 (b): run twice in separate processes and compare stdout with `cmp`.
// Prints one result document per line, in this order. Output depends only on the fixed
// configurations below (no timings, no error descriptions).
let configuration = ExplorationConfiguration(seed: 0, runs: 100, maxSteps: 30)
let cart = try await explore(
    Cart.specification,
    actions: Cart.generator,
    configuration: configuration
) {
    Cart.makeSystem(.removesFirstItem)
}
let search = try await explore(
    SyncSearch.specificationA(SyncSearchIndexedAction.self),
    actions: SyncSearch.indexedGenerator,
    configuration: configuration
) {
    SyncSearch.makeIndexedSystem(.buggy)
}
let throwingSpecification = Specification<ThrowingState, ThrowingAction> {
    Invariant("throwing.non-negative") { $0.value >= 0 }
}
let throwing = try await explore(throwingSpecification, actions: ThrowingSystem.generator, configuration: configuration) {
    ThrowingSystem()
}
for bytes in [
    try cart.document(codec: .codable).jsonBytes(),
    try search.document(codec: .codable).jsonBytes(),
    try throwing.document(codec: .codable(name: { $0.rawValue })).jsonBytes(),
] {
    print(String(decoding: bytes, as: UTF8.self))
}
