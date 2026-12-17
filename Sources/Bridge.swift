import Foundation
import Darwin

struct Drive: Identifiable, Equatable {
    let id: Int
    let name: String
}

struct CommandResult {
    let status: Int32
    let output: String
    let rawOutput: Data

    init(status: Int32, output: String, rawOutput: Data? = nil) {
        self.status = status
        self.output = output
        self.rawOutput = rawOutput ?? Data(output.utf8)
    }
}

enum BridgeError: LocalizedError {
    case cleaningUnavailable(String)
    case engineMissing
    case timedOut(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .cleaningUnavailable(let message):
            return message
        case .engineMissing:
            return "OpenCBM engine missing. Use a build that includes the engine or install it for development."
        case .timedOut(let seconds):
            return "The drive operation timed out after \(Int(seconds)) seconds."
        }
    }
}

enum Bridge {
    typealias OutputHandler = @MainActor @Sendable (String) -> Void

    static func diskProgress(_ output: String) -> Double? {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            guard let percent = line.lastIndex(of: "%"),
                  let colon = line.firstIndex(of: ":"), colon < percent,
                  let track = Int(line[..<colon].trimmingCharacters(in: .whitespaces)),
                  (1...35).contains(track) else { continue }
            let digits = line[..<percent].reversed().prefix { $0.isASCII && $0.isNumber }
            if let value = Int(String(digits.reversed())), (0...100).contains(value) {
                return Double(value) / 100
            }
        }
        return nil
    }

    static func processedDiskSectors(_ output: String) -> Int? {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            guard let percent = line.lastIndex(of: "%"), let colon = line.firstIndex(of: ":"),
                  colon < percent,
                  let track = Int(line[..<colon].trimmingCharacters(in: .whitespaces)),
                  (1...35).contains(track) else { continue }
            let suffix = line.suffix(from: line.index(after: percent))
            let fields = suffix.split(separator: "/")
            guard fields.count == 2 else { continue }
            let total = Int(fields[1].trimmingCharacters(in: .whitespaces))
            guard total == D64.blockCount,
                  let count = Int(fields[0].trimmingCharacters(in: .whitespaces)),
                  count >= 0 && count <= D64.blockCount else { continue }
            return count
        }
        return nil
    }

    static func formattedTracks(_ output: String) -> Int? {
        let tracks = output.split(whereSeparator: \.isNewline)
            .filter { $0.allSatisfy { $0 == "#" } }.map(\.count).max() ?? 0
        return tracks == 0 ? nil : min(tracks, 35)
    }

    static func formatProgress(_ output: String) -> Double? {
        formattedTracks(output).map { Double($0) / 35 }
    }

    static func driveCommandSucceeded(_ result: CommandResult) -> Bool {
        guard result.status == 0 else { return false }
        for line in result.output.split(whereSeparator: \.isNewline).reversed() {
            let status: Substring
            if line.hasPrefix("[Info] ") {
                status = line.dropFirst(7)
            } else if line.hasPrefix("[Warning] ") {
                status = line.dropFirst(10)
            } else {
                status = line
            }
            let fields = status.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 4, let code = Int(fields[0].trimmingCharacters(in: .whitespaces)),
                  Int(fields[2].trimmingCharacters(in: .whitespaces)) != nil,
                  Int(fields[3].trimmingCharacters(in: .whitespaces)) != nil else { continue }
            return code == 0
        }
        return false
    }

    static func readDirectory(adapter: String, drive: Int) async throws -> CommandResult {
        try await run(adapter: adapter, arguments: ["--raw", "dir", String(drive)])
    }

    static func readFile(named name: String, adapter: String, drive: Int, output: URL) async throws -> CommandResult {
        try await run(adapter: adapter,
                      arguments: ["--read", "--no-progress", "--output=\(output.path)", "--", String(drive), name],
                      tool: "cbmcopy", timeout: 300)
    }

    static func copyFile(_ file: D64.PreparedFile, adapter: String, drive: Int) async throws -> CommandResult {
        let manager = FileManager.default
        let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent("payload")
        try file.data.write(to: source)
        // cbmcopy converts lowercase ASCII letters to the unshifted PETSCII used in the D64 directory.
        let outputName = file.name.lowercased()
        return try await run(
            adapter: adapter,
            arguments: ["--write", "--raw", "--no-progress", "--output=\(outputName)",
                        "--file-type=\(file.kind.label.prefix(1))", String(drive), source.path],
            tool: "cbmcopy", timeout: 300
        )
    }

    static func cleanHead(adapter: String, drive: Int, program: URL) async throws {
        let manager = FileManager.default
        let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: scratch) }
        let snapshot = scratch.appendingPathComponent("drive-memory")
        let unit = String(drive)

        func download(_ address: String, count: Int) async throws -> Data {
            let result = try await run(adapter: adapter, arguments: ["download", unit, address, String(count), snapshot.path])
            guard result.status == 0 else {
                throw BridgeError.cleaningUnavailable("Could not read drive memory.\n" + result.output)
            }
            return try Data(contentsOf: snapshot)
        }

        // Check the drive ROM's motor and phase handling before running the 1541 routine.
        for (address, bytes) in [("0xf982", Data([0xAD, 0x00, 0x1C, 0x09, 0x04])),
                                 ("0xfa65", Data([0xAE, 0x00, 0x1C, 0xE8, 0x8A, 0x29, 0x03]))] {
            guard try await download(address, count: bytes.count) == bytes else {
                throw BridgeError.cleaningUnavailable("This drive ROM does not match the supported 1541 controller.")
            }
        }
        let data = try Data(contentsOf: program)
        let uploaded = try await run(adapter: adapter, arguments: ["upload", unit, "0x0500", program.path])
        guard uploaded.status == 0, try await download("0x0500", count: data.count) == data else {
            throw BridgeError.cleaningUnavailable("Could not verify the cleaning routine in drive RAM.")
        }
        let started = try await run(adapter: adapter,
                                    arguments: ["command", "-e", unit, "M-E", "0", "5"])
        guard started.status == 0 else {
            throw BridgeError.cleaningUnavailable("The drive did not accept the cleaning command.\n" + started.output)
        }

        // The drive restores its original phase and switches the spindle off on its own.
        // Avoid IEC traffic until the routine has returned, even if the host is faster.
        try await Task.sleep(nanoseconds: 17_000_000_000)
        let marker = try await download("0x05ff", count: 1)
        if marker == Data([0x11]) {
            throw BridgeError.cleaningUnavailable(
                "The drive refused to start. Read a directory from a data floppy, wait for the motor to stop, then insert the cleaning disk and retry."
            )
        }
        guard marker == Data([0x42]) else {
            throw BridgeError.cleaningUnavailable("Could not confirm completion of the cleaning cycle.")
        }
    }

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
                    timeout: TimeInterval = 30, onOutput: OutputHandler? = nil) async throws -> CommandResult {
        let command = ["--adapter=\(adapter)"] + arguments
        if let resources = Bundle.main.resourceURL {
            let executable = resources.appendingPathComponent("bin/" + tool)
            if FileManager.default.isExecutableFile(atPath: executable.path) {
                return try await run(
                    executable: executable, arguments: command,
                    timeout: timeout, bundledResources: resources, onOutput: onOutput
                )
            }
        }
        let candidates = ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + tool }
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw BridgeError.engineMissing
        }
        return try await run(executable: URL(fileURLWithPath: path), arguments: command, timeout: timeout, onOutput: onOutput)
    }

    static func fullDiskCopied(_ result: CommandResult) -> Bool {
        // OpenCBM 0.4.99.104 can report exit status zero after a failed or partial copy.
        result.status == 0 && result.output.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces) == "\(D64.blockCount) blocks copied."
        }
    }

    static func transfer(adapter: String, drive: Int, imageToWrite: Data? = nil,
                         onOutput: OutputHandler? = nil) async throws -> (CommandResult, Data?) {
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
        let result = try await run(adapter: adapter, arguments: arguments, tool: "d64copy", timeout: 300, onOutput: onOutput)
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
                    bundledResources: URL? = nil, onOutput: OutputHandler? = nil) async throws -> CommandResult {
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

            var lastOutputCount = 0
            do {
                while process.isRunning {
                    try Task.checkCancellation()
                    guard ProcessInfo.processInfo.systemUptime < deadline else {
                        throw BridgeError.timedOut(timeout)
                    }
                    if let onOutput, let data = try? Data(contentsOf: outputURL), data.count > lastOutputCount {
                        lastOutputCount = data.count
                        await onOutput(String(decoding: data, as: UTF8.self))
                    }
                    try await Task.sleep(nanoseconds: 100_000_000)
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
            return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self), rawOutput: data)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
