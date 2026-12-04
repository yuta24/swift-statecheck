import Foundation

@main
enum Demo {
    @MainActor
    static func main() async {
        do {
            let result = try await run(arguments: Array(CommandLine.arguments.dropFirst()))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(result)
            print(String(decoding: data, as: UTF8.self))
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private struct UsageError: Error, CustomStringConvertible {
        let description = "Usage: VerticalSlice explore buggy|fixed or VerticalSlice replay buggy|fixed <report.json>"
    }

    @MainActor
    private static func run(arguments: [String]) async throws -> ExplorationReport {
        guard arguments.count >= 2, let variant = SearchVariant(rawValue: arguments[1]) else { throw UsageError() }
        let explorer = Explorer { SearchSystem(variant) }
        switch (arguments[0], arguments.count) {
        case ("explore", 2):
            return await explorer.explore(ExplorationConfiguration())
        case ("replay", 3):
            let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
            let document = try JSONDecoder().decode(TraceDocument.self, from: data)
            return await explorer.replay(document.trace)
        default:
            throw UsageError()
        }
    }
}
