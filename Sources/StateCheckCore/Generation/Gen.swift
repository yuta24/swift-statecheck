// Provisional limit on the span of array length choices.
private let maximumArrayCountRangeWidth = 10_000

/// A generator of values driven by a `ChoiceSource`. Shrinking happens on the choice sequence,
/// so generators carry no shrinker of their own.
///
/// Closures are `@MainActor @Sendable` (decision D2): they run on the main actor during a trial,
/// so they may capture non-`Sendable` state that lives there (e.g. the `State` passed to
/// `ActionKind.generate`).
public struct Gen<Value>: Sendable {
    @usableFromInline
    let body: @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value

    public init(_ run: @escaping @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value) {
        self.body = run
    }

    @MainActor
    public func run(_ source: inout ChoiceSource) throws(GenerationStop) -> Value {
        try body(&source)
    }

    public func map<T>(_ transform: @escaping @MainActor @Sendable (Value) -> T) -> Gen<T> {
        Gen<T> { (source: inout ChoiceSource) throws(GenerationStop) -> T in
            transform(try run(&source))
        }
    }

    public func flatMap<T>(_ transform: @escaping @MainActor @Sendable (Value) -> Gen<T>) -> Gen<T> {
        Gen<T> { (source: inout ChoiceSource) throws(GenerationStop) -> T in
            try transform(run(&source)).run(&source)
        }
    }
}

extension Gen where Value: Sendable {
    public static func always(_ value: Value) -> Gen<Value> {
        Gen { _ in value }
    }
}

extension Gen {
    /// Picks an element by index; shrinks toward the first element. Empty `elements` is a
    /// generator failure (`emptyDomain`). Main-actor isolated so that non-`Sendable` elements
    /// obtained from the state can be used.
    @MainActor
    public static func element(of elements: [Value]) -> Gen<Value> {
        Gen { (source: inout ChoiceSource) throws(GenerationStop) -> Value in
            guard !elements.isEmpty else {
                throw .generatorFailure(GeneratorFailure(code: .emptyDomain))
            }
            let index = try source.draw(upTo: UInt64(elements.count - 1))
            return elements[Int(index)]
        }
    }

    /// Picks one generator by index, then runs it. Empty `generators` is `emptyDomain`.
    public static func oneOf(_ generators: [Gen<Value>]) -> Gen<Value> {
        Gen { (source: inout ChoiceSource) throws(GenerationStop) -> Value in
            guard !generators.isEmpty else {
                throw .generatorFailure(GeneratorFailure(code: .emptyDomain))
            }
            let index = try source.draw(upTo: UInt64(generators.count - 1))
            return try generators[Int(index)].run(&source)
        }
    }

    /// Draws the length first (offset from `count.lowerBound`), then the elements.
    /// A negative lower bound or a difference between bounds greater than 10,000 is `invalidCount`.
    public static func array(of element: Gen<Value>, count: ClosedRange<Int>) -> Gen<[Value]> {
        Gen<[Value]> { (source: inout ChoiceSource) throws(GenerationStop) -> [Value] in
            guard count.lowerBound >= 0 else {
                throw .generatorFailure(GeneratorFailure(code: .invalidCount))
            }
            let width = count.upperBound - count.lowerBound
            guard width <= maximumArrayCountRangeWidth else {
                throw .generatorFailure(GeneratorFailure(code: .invalidCount))
            }
            let offset = try source.draw(upTo: UInt64(width))
            let length = count.lowerBound + Int(offset)
            var result: [Value] = []
            for _ in 0..<length {
                result.append(try element.run(&source))
            }
            return result
        }
    }
}

extension Gen where Value == Int {
    /// Any range, including `Int.min...Int.max`. The recorded choice `k` is the rank of the value
    /// in the order `t, t+1, t-1, t+2, t-2, …` (values outside the range skipped), where `t` is the
    /// element of the range closest to zero. Shrinks toward `t`.
    public static func int(in range: ClosedRange<Int>) -> Gen<Int> {
        let target = min(max(0, range.lowerBound), range.upperBound)
        let positiveCount = UInt64(range.upperBound - target)
        let negativeCount = UInt64((range.lowerBound - target).magnitude)
        let pairs = min(positiveCount, negativeCount)
        return Gen { (source: inout ChoiceSource) throws(GenerationStop) -> Int in
            let rank = try source.draw(upTo: positiveCount + negativeCount)
            if rank <= 2 * pairs {
                let half = Int(rank / 2)
                return rank.isMultiple(of: 2) ? target - half : target + half + 1
            }
            let distance = rank - pairs
            if positiveCount > negativeCount {
                return target + Int(distance)
            }
            // The negative side can reach one magnitude past Int.max, at Int.min.
            return target &- Int(truncatingIfNeeded: distance)
        }
    }
}

extension Gen where Value == Bool {
    /// Shrinks toward `false`.
    public static var bool: Gen<Bool> {
        Gen { (source: inout ChoiceSource) throws(GenerationStop) -> Bool in
            try source.draw(upTo: 1) == 1
        }
    }
}
