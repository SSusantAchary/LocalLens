import CryptoKit
import Foundation
import LocalLensKit

struct ModelSetup: Sendable {
    struct Manifest: Decodable {
        let id: String
        let revision: String
        let totalBytes: Int64
        let files: [String: String]
    }

    let configuration: URL
    let checkpoint: URL

    func manifest() throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: configuration))
    }

    func install() async throws {
        let manifest = try manifest()
        let root = checkpoint.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let staging = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let origin = URL(string: "https://huggingface.co")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        for (name, hash) in manifest.files.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let address = origin.appending(path: "\(manifest.id)/resolve/\(manifest.revision)/\(name)")
            let (download, response) = try await session.download(from: address)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw SearchFailure("The model download could not be completed.")
            }
            guard try digest(download) == hash else { throw SearchFailure("A downloaded file failed checksum verification.") }
            let destination = staging.appending(path: name)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: download, to: destination)
        }
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: checkpoint.path) {
            _ = try FileManager.default.replaceItemAt(checkpoint, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: checkpoint)
        }
    }

    private func digest(_ file: URL) throws -> String {
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        var digest = SHA256()
        while let bytes = try reader.read(upToCount: 1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            digest.update(data: bytes)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
