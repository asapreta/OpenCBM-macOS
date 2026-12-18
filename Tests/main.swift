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

let resources = URL(fileURLWithPath: "/Test App/Contents/Resources")
let config = try await Bridge.run(
    executable: shell,
    arguments: ["-c", "cat \"$OPENCBM_HOME/etc/opencbm.conf\""],
    timeout: 5,
    bundledResources: resources
)
precondition(config.status == 0)
precondition(config.output.contains("location=/Test App/Contents/Resources/lib/libopencbm-xum1541.dylib"))
precondition(config.output.contains("location=/Test App/Contents/Resources/lib/libopencbm-xu1541.dylib"))
print("Bundled engine configuration passed")

precondition(Bridge.fullDiskCopied(CommandResult(status: 0, output: "progress\r\n683 blocks copied.\n")))
precondition(!Bridge.fullDiskCopied(CommandResult(status: 0, output: "682 blocks copied.\n")))
precondition(!Bridge.fullDiskCopied(CommandResult(status: 1, output: "683 blocks copied.\n")))

func testDiskImages() throws {
    let manager = FileManager.default
    let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: scratch) }

    let payload = Data((0..<510).map { UInt8($0 % 256) })
    let program = scratch.appendingPathComponent("demo.prg")
    try payload.write(to: program)
    var files = [D64File(url: program)]
    for name in ["readme.txt", "sound.sid", "music.mid", "picture.koa", "other.seq",
                 "abcdefghijklmnop1.txt", "abcdefghijklmnop2.txt", "empty.txt"] {
        let file = scratch.appendingPathComponent(name)
        if name == "empty.txt" {
            try Data().write(to: file)
        } else {
            try Data(name.utf8).write(to: file)
        }
        files.append(D64File(url: file))
    }

    let data = try D64.create(name: "Kábul Spy", files: files)
    precondition(data.count == 174_848)
    let bam = 357 * 256
    let directory = bam + 256
    precondition(Array(data[bam..<(bam + 3)]) == [18, 1, 0x41])
    precondition(String(decoding: data[(bam + 0x90)..<(bam + 0x99)], as: UTF8.self) == "KABUL SPY")
    precondition(Array(data[directory..<(directory + 5)]) == [18, 2, 0x82, 17, 0])
    precondition(Array(data[(directory + 256)..<(directory + 259)]) == [0, 255, 0x81])
    precondition(Array(data[(directory + 30)..<(directory + 32)]) == [3, 0])
    precondition(data[bam + 17 * 4] == 10 && data[bam + 18 * 4] == 16)
    precondition(data[bam + 17 * 4 + 1] == 0)
    let idA = directory + 6 * 32 + 5
    let idB = idA + 32
    precondition(data[idA..<(idA + 16)] != data[idB..<(idB + 16)])

    let firstBlock = 336 * 256
    var recovered = Data()
    for (index, size) in [254, 254, 2].enumerated() {
        let offset = firstBlock + index * 256
        recovered.append(data[(offset + 2)..<(offset + 2 + size)])
    }
    precondition(recovered == payload)
    precondition(Array(data[(firstBlock + 512)..<(firstBlock + 514)]) == [0, 3])

    let emptyBlock = firstBlock + 10 * 256
    precondition(Array(data[emptyBlock..<(emptyBlock + 2)]) == [0, 1])

    try testImageBrowsing(data, files: files, firstBlock: firstBlock, directory: directory)

    let full = scratch.appendingPathComponent("full.seq")
    try Data(repeating: 33, count: 664 * 254).write(to: full)
    let filled = try D64.create(name: "FULL", files: [D64File(url: full)])
    precondition(Array(filled[(directory + 30)..<(directory + 32)]) == [0x98, 0x02])
    do {
        _ = try D64.create(name: "FULL", files: [D64File(url: full), files[0]])
        fatalError("Expected disk-full error")
    } catch D64Error.diskFull {}

    var mapped = data + Data(repeating: 1, count: 683)
    let unmapped = try D64.diskPayload(mapped)
    precondition(unmapped == data)
    mapped[mapped.count - 1] = 2
    do {
        _ = try D64.diskPayload(mapped)
        fatalError("Expected sector error")
    } catch D64Error.sectorErrors {}
}
func testImageBrowsing(_ data: Data, files: [D64File], firstBlock: Int, directory: Int) throws {
    let image = try D64.Image(data: data)
    precondition(image.listing.heading == "KABUL SPY  00 2A")
    precondition(image.listing.entries.count == files.count)
    for (entry, file) in zip(image.listing.entries, files) {
        precondition(image.canCopy(entry))
        let extracted = try image.contents(of: entry)
        let expected = try Data(contentsOf: file.url)
        precondition(extracted == expected)
    }

    let extended = try D64.Image(data: data + Data(repeating: 0, count: 7 * 17 * 256))
    precondition(extended.listing.entries.count == files.count)

    var cyclic = data
    cyclic[firstBlock] = 17
    cyclic[firstBlock + 1] = 0
    let damaged = try D64.Image(data: cyclic)
    do {
        _ = try damaged.contents(of: damaged.listing.entries[0])
        fatalError("Expected cyclic chain error")
    } catch D64Error.invalidChain(_) {}

    var directoryLoop = data
    directoryLoop[directory + 1] = 1
    do {
        _ = try D64.Image(data: directoryLoop)
        fatalError("Expected cyclic directory error")
    } catch D64Error.invalidDirectory {}

    var errorMap = data + Data(repeating: 1, count: 683)
    errorMap[data.count + firstBlock / 256] = 5
    let mappedImage = try D64.Image(data: errorMap)
    do {
        _ = try mappedImage.contents(of: mappedImage.listing.entries[0])
        fatalError("Expected sector map error")
    } catch D64Error.sectorErrors {}
}
try testDiskImages()
print("D64 geometry, file bytes, block allocation, duplicate names, capacity and error maps passed")

precondition(Bridge.diskProgress("OpenCBM\r 7: .... 41% 280/683\r") == 0.41)
precondition(Bridge.diskProgress(" 7: .... 41% 280/683\r 8: ... 5") == 0.41)
precondition(Bridge.diskProgress("[Info] 100% USB") == nil)
precondition(Bridge.formatProgress("###\n00, OK,00,00") == 3.0 / 35)
precondition(Bridge.driveCommandSucceeded(CommandResult(status: 0, output: "[Info] 00, OK,00,00\n")))
precondition(!Bridge.driveCommandSucceeded(CommandResult(status: 0, output: "35 tracks\n")))
precondition(!Bridge.driveCommandSucceeded(CommandResult(status: 0, output: "[Info] 00, OK,00,00\n[Warning] 63, FILE EXISTS,00,00\n")))
precondition(D64.formatName("Árvore,1") == "ARVORE-1")
print("Disk and format progress and drive status validation passed")

precondition(D64.blocks(for: 0) == 1)
precondition(D64.blocks(for: 254) == 1)
precondition(D64.blocks(for: 255) == 2)
precondition(D64.freeBlocks(in: "631 blocks free.\n00, OK,00,00\n") == 631)
precondition(D64.freeBlocks(in: "0 BLOCKS FREE.") == 0)
precondition(D64.freeBlocks(in: "74, DRIVE NOT READY,00,00") == nil)

precondition(Bridge.processedDiskSectors("18: .... 53% 365/683\r") == 365)
precondition(Bridge.processedDiskSectors("18: .... 53% 365/68") == nil)
precondition(D64.processedDataBlocks(afterSectors: 357) == 357)
precondition(D64.processedDataBlocks(afterSectors: 365) == 357)
precondition(D64.processedDataBlocks(afterSectors: 377) == 358)
precondition(D64.processedDataBlocks(afterSectors: 683) == 664)
precondition(D64.processedDataBlocks(afterTracks: 18) == 357)
precondition(D64.processedDataBlocks(afterTracks: 35) == 664)

var directoryBytes = Data("0 \"MY DISK\" 01 2A\n2 \"DEMO\" PRG\n3 \"A/B\" SEQ<\n1 \"OPEN\" *PRG\n1 \"DATA\" REL\n4 \"WILD*\" PRG\n1 \"".utf8)
directoryBytes.append(contentsOf: [0xC1, 0x42])
directoryBytes.append(Data("\" USR\n657 BLOCKS FREE.\n00, OK,00,00\r".utf8))
let floppyDirectory = CommodoreDirectory(raw: directoryBytes)
precondition(floppyDirectory.heading == "MY DISK  01 2A")
precondition(floppyDirectory.entries.map(\.kind) == ["PRG", "SEQ", "PRG", "REL", "PRG", "USR"])
precondition(floppyDirectory.entries[0].readArgument == "demo")
precondition(floppyDirectory.entries[1].macName == "A_B.seq")
precondition(floppyDirectory.entries[5].readArgument == "Ab")
precondition(floppyDirectory.entries[2...4].allSatisfy { !floppyDirectory.canCopy($0) })
precondition(D64.freeBlocks(in: floppyDirectory.text) == 657)
let duplicateListing = CommodoreDirectory(raw: Data("1 \"A\" PRG\n1 \"A\" SEQ\n".utf8))
precondition(duplicateListing.entries.allSatisfy { !duplicateListing.canCopy($0) })
print("Commodore directory selection, PETSCII filenames and export eligibility passed")

let emptyImage = try D64.createEmpty(name: "BLANK")
precondition(emptyImage.count == D64.imageSize)
let emptyDirectory = try D64.Image(data: emptyImage).listing
precondition(emptyDirectory.heading == "BLANK  00 2A" && emptyDirectory.entries.isEmpty)
for name in ["demo.PRG", "notes.txt", "1!demo", "2!!demo", "demo.d6z", "game.CRT"] {
    precondition(D64.allowsLooseSelection(URL(fileURLWithPath: name)))
}
for name in ["demo.D64", "demo.d71", "demo.d81", "demo.t64", "photo.png", "readme"] {
    precondition(!D64.allowsLooseSelection(URL(fileURLWithPath: name)))
}
