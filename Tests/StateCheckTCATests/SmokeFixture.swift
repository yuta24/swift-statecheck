#if TCA
import ComposableArchitecture

enum SmokeFixture {
    @ObservableState
    struct State {
        var count = 0
    }

    enum Action: Equatable {
        case decrement
    }

    static func reduce(_ state: inout State, _ action: Action, allowsNegative: Bool) {
        switch action {
        case .decrement:
            if allowsNegative || state.count > 0 {
                state.count -= 1
            }
        }
    }
}
#endif
