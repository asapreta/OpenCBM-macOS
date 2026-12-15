import Foundation
struct Drive: Identifiable, Equatable { let id: Int; let name: String }
struct CommandResult { let status: Int32; let output: String }
enum Bridge {
    static func drives(_ output: String) -> [Drive] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let n = Int(parts[0].trimmingCharacters(in: .whitespaces)), (4...30).contains(n) else { return nil }
            return Drive(id: n, name: parts[1].trimmingCharacters(in: .whitespaces))
        }
    }
    static func run(adapter: String, arguments: [String]) async throws -> CommandResult {
        try await Task.detached(priority: .userInitiated) {
            let candidates = [Bundle.main.resourceURL?.appendingPathComponent("bin/cbmctrl").path, "/opt/homebrew/bin/cbmctrl", "/usr/local/bin/cbmctrl"].compactMap { $0 }
            guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { throw NSError(domain: "OpenCBM", code: 1, userInfo: [NSLocalizedDescriptionKey: "OpenCBM engine not installed. This development build requires OpenCBM."]) }
            let process = Process(); let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = ["--adapter=\(adapter)"] + arguments
            process.standardOutput = pipe; process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
        }.value
    }
}
