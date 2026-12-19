import Darwin
import Foundation

public struct WorkerConfiguration: Sendable {
    public let python: URL
    public let script: URL
    public let manifest: URL
    public let model: URL

    public init(python: URL, script: URL, manifest: URL, model: URL) {
        self.python = python
        self.script = script
        self.manifest = manifest
        self.model = model
    }

    public static func bundled(model: URL) -> Self {
        let environment = ProcessInfo.processInfo.environment
        let resources = Bundle.main.bundleURL.appending(path: "Contents/Resources/Runtime", directoryHint: .isDirectory)
        let runtime = environment["LOCALLENS_RUNTIME"].map { URL(filePath: $0) }
            ?? resources.appending(path: "python")
        let worker = environment["LOCALLENS_WORKER"].map { URL(filePath: $0) }
            ?? resources.appending(path: "worker")
        return Self(python: runtime.appending(path: "bin/python3.12"),
                    script: worker.appending(path: "mlx_one_worker/main.py"),
                    manifest: worker.appending(path: "ModelManifest.json"), model: model)
    }
}

public struct WorkerFailure: LocalizedError, Sendable {
    public let code: String
    public let message: String
    public var errorDescription: String? { message }
}

public struct WorkerResult: Decodable, Sendable {
    public let operations: [String]?
    public let loaded: Bool?
    public let vectors: [[Float]]?
    public let dimensions: Int?
    public let model: String?
    public let revision: String?
    public let device: String?
    public let peakBytes: UInt64?
}

public enum EmbeddingInput: String, Encodable, Sendable {
    case query, document
}

public protocol TextEmbedding: Sendable {
    func embed(_ texts: [String], input: EmbeddingInput) async throws -> WorkerResult
}

public final class WorkerClient: TextEmbedding, @unchecked Sendable {
    private struct Request: Encodable {
        let id = UUID().uuidString
        let version = 1
        let operation: String
        let profile = "bge-small-en-fp32"
        let texts: [String]?
        let inputType: EmbeddingInput?
    }

    private struct Response: Decodable {
        struct Failure: Decodable {
            let code: String
            let message: String
        }
        let id: String
        let version: Int
        let status: String
        let result: WorkerResult?
        let error: Failure?
    }

    private let configuration: WorkerConfiguration
    // All accesses to process state occur on this queue.
    private let queue = DispatchQueue(label: "locallens.inference")
    private var useGPU: Bool
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()

    public init(configuration: WorkerConfiguration, useGPU: Bool = true) {
        self.configuration = configuration
        self.useGPU = useGPU
    }

    public func setGPUEnabled(_ enabled: Bool) {
        queue.async {
            guard self.useGPU != enabled else { return }
            self.useGPU = enabled
            self.stop()
        }
    }

    deinit {
        stop()
    }

    public func handshake() async throws -> WorkerResult {
        try await request(Request(operation: "handshake", texts: nil, inputType: nil))
    }

    public func unload() async throws {
        _ = try await request(Request(operation: "unload_model", texts: nil, inputType: nil))
    }

    public func embed(_ texts: [String], input: EmbeddingInput) async throws -> WorkerResult {
        try await request(Request(operation: "embed_text", texts: texts, inputType: input))
    }

    private final class CancellationFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func cancel() { lock.lock(); value = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    private func request(_ request: Request) async throws -> WorkerResult {
        try Task.checkCancellation()
        let cancelled = CancellationFlag()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WorkerResult, Error>) in
                queue.async {
                    if cancelled.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    continuation.resume(with: Result { try self.exchange(request) })
                }
            }
        } onCancel: {
            cancelled.cancel()
        }
        try Task.checkCancellation()
        return result
    }

    private func exchange(_ request: Request) throws -> WorkerResult {
        let response: Response
        do {
            if process?.isRunning != true {
                stop()
                try launch()
            }
            guard let input else { throw transportFailure() }
            var bytes = try JSONEncoder().encode(request)
            bytes.append(0x0A)
            try transfer(bytes, to: input, until: .now() + .seconds(30))
            response = try JSONDecoder().decode(Response.self, from: readLine())
            guard response.id == request.id, response.version == 1 else { throw transportFailure() }
        } catch {
            stop()
            throw error
        }

        if response.status == "ok", let result = response.result { return result }
        if let failure = response.error {
            throw WorkerFailure(code: failure.code, message: failure.message)
        }
        stop()
        throw transportFailure()
    }

    private func launch() throws {
        guard FileManager.default.isExecutableFile(atPath: configuration.python.path),
              FileManager.default.fileExists(atPath: configuration.script.path) else {
            throw WorkerFailure(code: "runtime_missing", message: "The local inference runtime is unavailable.")
        }
        let request = Pipe()
        let response = Pipe()
        let process = Process()
        process.executableURL = configuration.python
        process.arguments = ["-I", "-B", "-u", configuration.script.path, "--model", configuration.model.path,
                             "--manifest", configuration.manifest.path, "--device", useGPU ? "gpu" : "cpu"]
        process.standardInput = request
        process.standardOutput = response
        process.standardError = FileHandle.nullDevice
        let writer = request.fileHandleForWriting.fileDescriptor
        guard fcntl(writer, F_SETNOSIGPIPE, 1) == 0, fcntl(writer, F_SETFL, O_NONBLOCK) == 0 else {
            throw transportFailure()
        }
        try process.run()
        self.process = process
        input = request.fileHandleForWriting
        output = response.fileHandleForReading
    }

    private func transfer(_ bytes: Data, to handle: FileHandle, until deadline: DispatchTime) throws {
        try bytes.withUnsafeBytes { storage in
            guard let start = storage.baseAddress else { return }
            let descriptor = handle.fileDescriptor
            var offset = 0
            while offset < storage.count {
                try waitForIO(descriptor, events: Int16(POLLOUT), until: deadline)
                let count = Darwin.write(descriptor, start + offset, storage.count - offset)
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                guard count > 0 else { throw transportFailure() }
                offset += count
            }
        }
    }

    private func readLine() throws -> Data {
        guard let output else { throw transportFailure() }
        let deadline = DispatchTime.now() + .seconds(30)
        let descriptor = output.fileDescriptor
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while buffer.count <= 512 * 1024 {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let frame = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                return frame
            }
            try waitForIO(descriptor, events: Int16(POLLIN), until: deadline)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw transportFailure() }
            buffer.append(contentsOf: chunk.prefix(count))
        }
        throw transportFailure()
    }

    private func waitForIO(_ descriptor: Int32, events: Int16, until deadline: DispatchTime) throws {
        var watched = pollfd(fd: descriptor, events: events, revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline.uptimeNanoseconds { break }
            let remaining = deadline.uptimeNanoseconds - now
            let status = poll(&watched, 1, Int32((remaining + 999_999) / 1_000_000))
            if status < 0, errno == EINTR { continue }
            if status > 0, watched.revents & events != 0 { return }
            if status != 0 { throw transportFailure() }
            break
        }
        throw WorkerFailure(code: "timeout", message: "Local inference timed out.")
    }

    private func stop() {
        try? input?.close()
        try? output?.close()
        if let process, process.isRunning { process.terminate() }
        process = nil
        input = nil
        output = nil
        buffer.removeAll()
    }

    private func transportFailure() -> WorkerFailure {
        WorkerFailure(code: "connection", message: "The local inference worker disconnected.")
    }
}
