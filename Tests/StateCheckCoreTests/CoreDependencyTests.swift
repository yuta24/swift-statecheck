#if os(macOS) || os(Linux)
import Foundation
import Testing

@Suite("T8: Core dependencies")
struct CoreDependencyTests {
    @Test func packageHasNoExternalDependencies() throws {
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("statecheck-t8-\(UUID())")
        try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: scratch) }

        let swift = Process()
        #if os(macOS)
        swift.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        #else
        swift.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        #endif
        swift.currentDirectoryURL = packageRoot
        swift.arguments = [
            "swift", "package", "--disable-sandbox",
            "--scratch-path", scratch.appendingPathComponent("build").path,
            "--cache-path", scratch.appendingPathComponent("cache").path,
            "--config-path", scratch.appendingPathComponent("config").path,
            "--security-path", scratch.appendingPathComponent("security").path,
            "show-dependencies", "--format", "json",
        ]
        var environment = ProcessInfo.processInfo.environment
        environment["CLANG_MODULE_CACHE_PATH"] = scratch.appendingPathComponent("clang").path
        swift.environment = environment

        let output = Pipe()
        swift.standardOutput = output
        try swift.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        swift.waitUntilExit()
        try #require(swift.terminationReason == .exit && swift.terminationStatus == 0)

        struct Graph: Decodable {
            let dependencies: [Graph]
        }
        let graph = try JSONDecoder().decode(Graph.self, from: data)
        #expect(graph.dependencies.isEmpty)
    }

    @Test func coreSourcesDoNotImportTesting() throws {
        let sources = packageRoot.appendingPathComponent("Sources/StateCheckCore")
        let paths = try FileManager.default.subpathsOfDirectory(atPath: sources.path)
            .filter { $0.hasSuffix(".swift") }
            .sorted()
        try #require(!paths.isEmpty)

        let declaration = #"""
            (?mx)
            (?: ^\h* | ;\h* )
            (?: @\w+ (?: \([^\n]*?\) )? \h+ )*
            (?: (?: public | package | internal | fileprivate | private ) \h+ )?
            import\s+
            (?: (?: typealias | struct | class | enum | protocol | let | var | func ) \s+ )?
            (?: Testing\b | `Testing` )
            """#
        for path in paths {
            let source = try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            #expect(source.range(of: declaration, options: .regularExpression) == nil, "Core imports Testing in \(path)")
        }
    }

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
#endif
