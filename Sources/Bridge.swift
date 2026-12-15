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

    static func run(adapter: String, arguments: [String], tool: String = "cbmctrl",
                    timeout: TimeInterval = 30) async throws -> CommandResult {
        let command = ["--adapter=\(adapter)"] + arguments
        if let resources = Bundle.main.resourceURL {
            let executable = resources.appendingPathComponent("bin/" + tool)
            if FileManager.default.isExecutableFile(atPath: executable.path) {
                return try await run(
                    executable: executable, arguments: command,
                    timeout: timeout, bundledResources: resources
                )
            }
        }
        let candidates = ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + tool }
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw BridgeError.engineMissing
        }
        return try await run(executable: URL(fileURLWithPath: path), arguments: command, timeout: timeout)
    }

    static func fullDiskCopied(_ result: CommandResult) -> Bool {
        // OpenCBM 0.4.99.104 can report exit status zero after a failed or partial copy.
        result.status == 0 && result.output.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces) == "\(D64.blockCount) blocks copied."
        }
    }

    static func transfer(adapter: String, drive: Int, imageToWrite: Data? = nil) async throws -> (CommandResult, Data?) {
        let manager = FileManager.default
        let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: scratch) }
        let image = scratch.appendingPathComponent("disk.d64")
        var arguments = ["--end-track=35"]
        if let imageToWrite {
            try imageToWrite.write(to: image)
            arguments += [image.path, String(drive)]
        } else {
            arguments += ["--error-map=always", String(drive), image.path]
        }
        let result = try await run(adapter: adapter, arguments: arguments, tool: "d64copy", timeout: 300)
        try Task.checkCancellation()
        guard fullDiskCopied(result), imageToWrite == nil else { return (result, nil) }
        let readback = try D64.imageForWriting(at: image)
        return (result, readback)
    }

    static func bundledConfiguration(resources: URL) -> String {
        let library = resources.appendingPathComponent("lib")
        return """
        [plugins]
        default=xum1541

        [xum1541]
        location=\(library.appendingPathComponent("libopencbm-xum1541.dylib").path)

        [xu1541]
        location=\(library.appendingPathComponent("libopencbm-xu1541.dylib").path)

        """
    }

    static func run(executable: URL, arguments: [String], timeout: TimeInterval,
                    bundledResources: URL? = nil) async throws -> CommandResult {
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
            if let bundledResources {
                let etc = scratch.appendingPathComponent("etc")
                try manager.createDirectory(at: etc, withIntermediateDirectories: false)
                try bundledConfiguration(resources: bundledResources)
                    .write(to: etc.appendingPathComponent("opencbm.conf"), atomically: true, encoding: .utf8)
                var environment = ProcessInfo.processInfo.environment
                environment["OPENCBM_HOME"] = scratch.path
                process.environment = environment
            }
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
                    process.interrupt()
                    let grace = ProcessInfo.processInfo.systemUptime + 0.5
                    while process.isRunning && ProcessInfo.processInfo.systemUptime < grace {
                        usleep(20_000)
                    }
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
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
