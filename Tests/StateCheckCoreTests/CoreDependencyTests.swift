#if os(macOS) || os(Linux)
import Foundation
import Testing

@Suite("T8: Core dependencies")
struct CoreDependencyTests {
    @Test func packageHasNoExternalDependencies() throws {
        struct Graph: Decodable {
            let dependencies: [Graph]
            let traits: [String]
        }
        let data = try packageOutput(["--disable-default-traits", "show-dependencies", "--format", "json"])
        let graph = try JSONDecoder().decode(Graph.self, from: data)
        #expect(graph.dependencies.isEmpty)
        #expect(graph.traits.isEmpty)
    }

    @Test func existingTargetsDoNotDependOnTCA() throws {
        let data = try packageOutput(["dump-package"])
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        let core = try #require(manifest.targets.first { $0.name == "StateCheckCore" })
        #expect(core.dependencies.isEmpty)
        for target in manifest.targets where target.name != "StateCheckTCA" && target.name != "StateCheckTCATests" {
            for dependency in target.dependencies {
                #expect(
                    dependency.name != "StateCheckTCA"
                        && dependency.name != "ComposableArchitecture"
                        && dependency.package?.lowercased() != "swift-composable-architecture",
                    "\(target.name) depends on \(dependency.name)"
                )
            }
        }
    }

    private func packageOutput(_ arguments: [String]) throws -> Data {
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("statecheck-t8-\(UUID())")
        let copy = scratch.appendingPathComponent("package")
        try fileManager.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: scratch) }
        for name in ["Package.swift", "Sources", "Tests"] {
            try fileManager.copyItem(
                at: packageRoot.appendingPathComponent(name),
                to: copy.appendingPathComponent(name)
            )
        }

        let swift = Process()
        #if os(macOS)
        swift.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        #else
        swift.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        #endif
        swift.currentDirectoryURL = copy
        swift.arguments = [
            "swift", "package", "--disable-sandbox",
            "--scratch-path", scratch.appendingPathComponent("build").path,
            "--cache-path", scratch.appendingPathComponent("cache").path,
            "--config-path", scratch.appendingPathComponent("config").path,
            "--security-path", scratch.appendingPathComponent("security").path,
        ] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["CLANG_MODULE_CACHE_PATH"] = scratch.appendingPathComponent("clang").path
        environment["SWIFTPM_MODULECACHE_OVERRIDE"] = scratch.appendingPathComponent("swift").path
        environment["XDG_CACHE_HOME"] = scratch.appendingPathComponent("cache").path
        swift.environment = environment

        let output = Pipe()
        swift.standardOutput = output
        try swift.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        swift.waitUntilExit()
        try #require(swift.terminationReason == .exit && swift.terminationStatus == 0)

        return data
    }

    @Test func coreSourcesDoNotImportTestingOrTCA() throws {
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
            (?: (?: Testing | ComposableArchitecture | StateCheckTCA )\b
              | `(?: Testing | ComposableArchitecture | StateCheckTCA )` )
            """#
        for path in paths {
            let source = try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            #expect(source.range(of: declaration, options: .regularExpression) == nil, "Forbidden Core import in \(path)")
        }
    }

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

private struct Manifest: Decodable {
    struct Target: Decodable {
        let name: String
        let dependencies: [Dependency]
    }

    struct Dependency: Decodable {
        private enum Kind: String, CodingKey {
            case byName, target, product
        }

        let name: String
        let package: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Kind.self)
            guard let kind = container.allKeys.first else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath, debugDescription: "Unknown manifest dependency kind"
                ))
            }
            var values = try container.nestedUnkeyedContainer(forKey: kind)
            name = try values.decode(String.self)
            package = kind == .product ? try values.decodeIfPresent(String.self) : nil
        }
    }

    let targets: [Target]
}
#endif
