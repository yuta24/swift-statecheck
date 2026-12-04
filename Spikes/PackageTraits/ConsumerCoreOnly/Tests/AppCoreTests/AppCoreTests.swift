import Testing
import AppCore

@Test func coreOnlyUsesLibCore() {
    #expect(AppInfo.core == "lib-core")
}
