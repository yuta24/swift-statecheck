struct SplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }

    /// The `multiplyHigh/1` mapping, consuming one output even for a singleton range.
    mutating func next(upTo maxValue: UInt64) -> UInt64 {
        Self.multiplyHigh(next(), upTo: maxValue)
    }

    /// With a range size that is not a power of two, the number of inputs per result can differ by one.
    static func multiplyHigh(_ value: UInt64, upTo maxValue: UInt64) -> UInt64 {
        if maxValue == .max {
            return value
        }
        return value.multipliedFullWidth(by: maxValue + 1).high
    }
}
