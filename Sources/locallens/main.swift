import Foundation
import LocalLensKit
import MLXOneWorkerClient

@main
struct Console {
    static func main() async {
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func run(_ args: [String]) async throws {
        let worker = WorkerClient(configuration: .bundled(model: LocalLensPaths.checkpoint))
        let store = try LocalSearch(database: LocalLensPaths.database, worker: worker)
        switch args.first {
        case "doctor":
            let reply = try await worker.handshake()
            try writeJSON(reply.operations ?? [])
        case "sources":
            try await writeJSON(store.sources())
        case "related":
            guard args.count == 2 else { throw usage }
            let url = URL(filePath: args[1]).standardizedFileURL
            try await writeJSON(store.related(toPath: url.path))
        case "index":
            guard args.count == 2 || (args.count == 3 && args[2] == "--keyword-only") else { throw usage }
            let source = try await store.addSource(URL(filePath: args[1], directoryHint: .isDirectory))
            try await writeJSON(store.index(source, semantic: !args.contains("--keyword-only")))
        case "search":
            guard args.count >= 2, args.count <= 3 else { throw usage }
            let results: [SearchHit]
            switch args.count == 3 ? args[2] : "--hybrid" {
            case "--keyword": results = try await store.keyword(args[1])
            case "--semantic": results = try await store.search(args[1], semanticOnly: true)
            case "--hybrid":
                do { results = try await store.search(args[1]) }
                catch {
                    FileHandle.standardError.write(Data("Using keyword search. \(error.localizedDescription)\n".utf8))
                    results = try await store.keyword(args[1])
                }
            default: throw usage
            }
            try writeJSON(results)
        default: throw usage
        }
    }

    private static var usage: SearchFailure {
        SearchFailure("""
            locallens-cli doctor | sources | index <folder> [--keyword-only]
            locallens-cli search <query> [--keyword | --semantic | --hybrid]
            locallens-cli related <indexed-file>
            """)
    }

    private static func writeJSON<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        FileHandle.standardOutput.write(data + Data([0x0A]))
    }
}
