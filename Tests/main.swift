import Foundation

let drives = Bridge.drives("8: 1540 or 1541 (XP1541)\n9: 1571\nerror: test\n8: duplicate\n99: invalid\n10: \n")
precondition(drives.map(\.id) == [8, 9])
precondition(drives.first?.name == "1540 or 1541 (XP1541)")
precondition(Bridge.drives("").isEmpty)

let shell = URL(fileURLWithPath: "/bin/sh")
let result = try await Bridge.run(executable: shell, arguments: ["-c", "printf output; printf error >&2; exit 7"], timeout: 5)
precondition(result.status == 7 && result.output == "outputerror")

do {
    _ = try await Bridge.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["20"], timeout: 0.2)
    fatalError("Expected a process timeout")
} catch BridgeError.timedOut {
    // Expected.
}

let pending = Task {
    try await Bridge.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["20"], timeout: 10)
}
try await Task.sleep(nanoseconds: 200_000_000)
pending.cancel()
do {
    _ = try await pending.value
    fatalError("Expected process cancellation")
} catch is CancellationError {
    // Expected.
}

print("Drive parsing, command output, timeout and cancellation passed")
