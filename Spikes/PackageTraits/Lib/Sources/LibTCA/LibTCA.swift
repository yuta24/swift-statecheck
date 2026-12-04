import LibCore

/// trait "TCA" が有効なときだけ Heavy を import する。
/// 無効なときは依存が落ちるため canImport ガードでコンパイルを通す。
public enum LibTCAInfo {
    public static let heavyAvailable: Bool = {
        #if canImport(Heavy)
        return true
        #else
        return false
        #endif
    }()
}
