import LibCtlCore

public enum LibCtlTCAInfo {
    public static let heavyAvailable: Bool = {
        #if canImport(Heavy)
        return true
        #else
        return false
        #endif
    }()
}
