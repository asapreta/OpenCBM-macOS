import Foundation
import Darwin

struct Drive: Identifiable, Equatable {
    let id: Int
    let name: String
}

struct CommandResult {
    let status: Int32
    let output: String
}

enum BridgeError: LocalizedError {
    case engineMissing
    case timedOut(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .engineMissing:
            return "OpenCBM engine missing. Use a build that includes the engine or install it for development."
        case .timedOut(let seconds):
            return "The drive operation timed out after \(Int(seconds)) seconds."
        }
    }
}

enum Bridge {
    static func drives(_ output: String) -> [Drive] {
        var seen = Set<Int>()
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                  let id = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                  (4...30).contains(id) else { return nil }
            let name = parts[1].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, seen.insert(id).inserted else { return nil }
            return Drive(id: id, name: name)
        }
    }

    static func run(adapter: String, arguments: [String]) async throws -> CommandResult {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("bin/cbmctrl").path,
            "/opt/homebrew/bin/cbmctrl",
            "/usr/local/bin/cbmctrl"
        ].compactMap { $0 }
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw BridgeError.engineMissing
        }
        return try await run(
            executable: URL(fileURLWithPath: path),
            arguments: ["--adapter=\(adapter)"] + arguments,
            timeout: 30
        )
    }

    static func run(executable: URL, arguments: [String], timeout: TimeInterval,
                    environment: [String: String]? = nil) async throws -> CommandResult {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let manager = FileManager.default
            let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: scratch, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            defer { try? manager.removeItem(at: scratch) }
            let outputURL = scratch.appendingPathComponent("output")
            try Data().write(to: outputURL)
            let output = try FileHandle(forWritingTo: outputURL)
            defer { try? output.close() }

            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let deadline = ProcessInfo.processInfo.systemUptime + timeout

            do {
                while process.isRunning {
                    try Task.checkCancellation()
                    guard ProcessInfo.processInfo.systemUptime < deadline else {
                        throw BridgeError.timedOut(timeout)
                    }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                try Task.checkCancellation()
            } catch {
                if process.isRunning {
                    // A blocked helper may ignore SIGTERM. Kill it before releasing the UI.
                    kill(process.processIdentifier, SIGKILL)
                }
                process.waitUntilExit()
                throw error
            }
            process.waitUntilExit()
            let data = try Data(contentsOf: outputURL)
            return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
