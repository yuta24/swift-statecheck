/// TCA の代わりになるダミーの重い依存。
/// 本実験では「解決・ビルドされるかどうか」の観測対象であり、中身は重要ではない。
public struct HeavyToken: Sendable, Equatable {
    public let name: String

    public init(name: String = "heavy") {
        self.name = name
    }
}
