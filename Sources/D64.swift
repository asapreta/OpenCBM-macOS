import Foundation

struct D64File: Identifiable {
    enum Kind: UInt8, CaseIterable {
        case sequential = 0x81
        case program = 0x82
        case user = 0x83

        var label: String {
            switch self {
            case .sequential: return "SEQ"
            case .program: return "PRG"
            case .user: return "USR"
            }
        }
    }

    let id = UUID()
    let url: URL
    var kind: Kind

    init(url: URL) {
        self.url = url
        switch url.pathExtension.lowercased() {
        case "prg": kind = .program
        case "usr": kind = .user
        default: kind = .sequential
        }
    }
}

enum D64Error: LocalizedError {
    case emptySelection, tooManyFiles, diskFull, invalidFile(String), invalidPRG(String)
    case invalidImage, invalidBrowserImage, sectorErrors, invalidDirectory, invalidChain(String)

    var errorDescription: String? {
        switch self {
        case .emptySelection: return "Add at least one file to create a D64."
        case .tooManyFiles: return "A 35-track D64 has room for 144 directory entries."
        case .diskFull: return "The selected files exceed the 664 file blocks on a 35-track D64."
        case .invalidFile(let name): return "\(name) is not a regular file."
        case .invalidPRG(let name): return "\(name) is too short to contain a PRG load address."
        case .invalidImage: return "Select a standard 35-track D64 (174,848 bytes, or 175,531 with an error map)."
        case .invalidBrowserImage: return "Select a 35-, 40- or 42-track D64 image."
        case .invalidDirectory: return "The D64 directory is damaged."
        case .invalidChain(let name): return "The sector chain for \(name) is damaged."
        case .sectorErrors: return "The D64 contains sector errors."
        }
    }
}

enum D64 {
    private static let looseExtensions: Set<String> = [
        "crt", "bin", "prg", "seq", "usr", "rel", "p00", "s00", "r00", "u00", "cvt",
        "lnx", "arc", "ark", "sda", "lha", "lzh", "sfx", "zip", "gz", "7z", "tar", "txt",
        "sid", "psid", "rsid", "kla", "koa", "koala", "art", "ocp", "fli", "bfl", "hbm",
        "pic", "cgx", "pet", "vsf", "m3u", "d6z", "g6z"
    ]

    static func allowsLooseSelection(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if looseExtensions.contains(ext) { return true }
        return ext.isEmpty && url.lastPathComponent.range(of: #"^[1-6]!{1,2}.+$"#, options: .regularExpression) != nil
    }

    static let payloadBytes = 254
    static let dataBlocks = 664

    static func blocks(for bytes: Int) -> Int {
        max(1, bytes / payloadBytes + (bytes % payloadBytes == 0 ? 0 : 1))
    }

    static func freeBlocks(in directory: String) -> Int? {
        for line in directory.split(whereSeparator: \.isNewline).reversed() {
            let fields = line.lowercased().split(whereSeparator: \.isWhitespace)
            guard fields.count == 3, fields[1] == "blocks",
                  fields[2] == "free." || fields[2] == "free",
                  let count = Int(fields[0]), (0...dataBlocks).contains(count) else { continue }
            return count
        }
        return nil
    }

    static let blockCount = 683
    static let imageSize = blockCount * 256
    private static let sectorsPerTrack = [0]
        + Array(repeating: 21, count: 17) + Array(repeating: 19, count: 7)
        + Array(repeating: 18, count: 6) + Array(repeating: 17, count: 5)
    static func processedDataBlocks(afterSectors processed: Int) -> Int {
        let processed = min(max(processed, 0), blockCount)
        let directoryStart = sectorsPerTrack.prefix(18).reduce(0, +)
        let directorySectors = min(max(processed - directoryStart, 0), sectorsPerTrack[18])
        return processed - directorySectors
    }

    static func processedDataBlocks(afterTracks tracks: Int) -> Int {
        let tracks = min(max(tracks, 0), 35)
        return processedDataBlocks(afterSectors: sectorsPerTrack.prefix(tracks + 1).reduce(0, +))
    }

    private static let trackStarts = sectorsPerTrack.reduce(into: [0]) { offsets, count in
        offsets.append(offsets[offsets.count - 1] + count * 256)
    }

    private struct Sector {
        let track: Int
        let number: Int

        var offset: Int { trackStarts[track] + number * 256 }
    }

    static func imageForWriting(at url: URL) throws -> Data {
        try diskPayload(readFile(url, limit: imageSize + blockCount + 1))
    }

    static func diskPayload(_ data: Data) throws -> Data {
        switch data.count {
        case imageSize:
            return data
        case imageSize + blockCount:
            guard data.suffix(blockCount).allSatisfy({ $0 == 1 }) else { throw D64Error.sectorErrors }
            return Data(data.prefix(imageSize))
        default:
            throw D64Error.invalidImage
        }
    }

    struct Image {
        private struct Link {
            let track: Int
            let sector: Int

            init(_ data: Data, at offset: Int) {
                track = Int(data[offset])
                sector = Int(data[offset + 1])
            }
        }

        private let data: Data
        private let tracks: Int
        private let sectorCount: Int
        private let fileStarts: [UUID: Link]
        private let directoryOffsets: Set<Int>
        let listing: CommodoreDirectory

        init(url: URL) throws {
            try self.init(data: D64.readFile(url, limit: 802 * 257 + 1))
        }

        init(data: Data) throws {
            let tracks: Int
            switch data.count {
            case 174_848, 175_531: tracks = 35
            case 196_608, 197_376: tracks = 40
            case 205_312, 206_114: tracks = 42
            default: throw D64Error.invalidBrowserImage
            }
            let sectorCount = D64.blockCount + (tracks - 35) * 17
            let bam = Sector(track: 18, number: 0).offset
            var visited: Set<Int> = [bam]
            try Self.checkError(data, offset: bam, sectorCount: sectorCount)
            let title = Self.displayName(data[(bam + 0x90)..<(bam + 0xA0)])
            let diskID = CommodoreDirectory.display(data[(bam + 0xA2)..<(bam + 0xA7)])
            var entries: [CommodoreDirectory.Entry] = []
            var fileStarts: [UUID: Link] = [:]
            var link = Link(data, at: bam)
            while link.track != 0 {
                guard let offset = Self.offset(link, tracks: tracks),
                      visited.insert(offset).inserted else { throw D64Error.invalidDirectory }
                try Self.checkError(data, offset: offset, sectorCount: sectorCount)
                for slot in 0..<8 {
                    let index = offset + 2 + slot * 32
                    let type = data[index]
                    let kinds = ["DEL", "SEQ", "PRG", "USR", "REL"]
                    let kind = Int(type & 0x0f)
                    guard type != 0, kinds.indices.contains(kind) else { continue }
                    let nameBytes = Array(data[(index + 3)..<(index + 19)])
                    let entry = CommodoreDirectory.Entry(
                        name: Self.displayName(nameBytes), petName: nameBytes,
                        readArgument: nil, kind: kinds[kind],
                        blocks: Int(data[index + 28]) + Int(data[index + 29]) * 256
                    )
                    entries.append(entry)
                    if type & 0x80 != 0, (1...3).contains(kind) {
                        fileStarts[entry.id] = Link(data, at: index + 1)
                    }
                }
                link = Link(data, at: offset)
            }
            self.data = data
            self.tracks = tracks
            self.sectorCount = sectorCount
            self.fileStarts = fileStarts
            directoryOffsets = visited
            listing = CommodoreDirectory(heading: "\(title)  \(diskID)", entries: entries)
        }

        func canCopy(_ entry: CommodoreDirectory.Entry) -> Bool {
            fileStarts[entry.id] != nil
        }

        func contents(of entry: CommodoreDirectory.Entry) throws -> Data {
            guard var link = fileStarts[entry.id], link.track != 0 else {
                throw D64Error.invalidChain(entry.name)
            }
            var visited = directoryOffsets
            var contents = Data()
            while link.track != 0 {
                guard let offset = Self.offset(link, tracks: tracks),
                      visited.insert(offset).inserted else { throw D64Error.invalidChain(entry.name) }
                try Self.checkError(data, offset: offset, sectorCount: sectorCount)
                link = Link(data, at: offset)
                let count = link.track == 0 ? link.sector - 1 : D64.payloadBytes
                guard count >= 0 else { throw D64Error.invalidChain(entry.name) }
                contents.append(contentsOf: data[(offset + 2)..<(offset + 2 + count)])
            }
            return contents
        }

        private static func offset(_ link: Link, tracks: Int) -> Int? {
            guard (1...tracks).contains(link.track) else { return nil }
            let sectors = link.track <= 35 ? D64.sectorsPerTrack[link.track] : 17
            guard link.sector < sectors else { return nil }
            return link.track <= 35
                ? Sector(track: link.track, number: link.sector).offset
                : (D64.blockCount + (link.track - 36) * 17 + link.sector) * 256
        }

        private static func checkError(_ data: Data, offset: Int, sectorCount: Int) throws {
            let mapStart = sectorCount * 256
            if data.count > mapStart, data[mapStart + offset / 256] != 1 {
                throw D64Error.sectorErrors
            }
        }

        private static func displayName(_ bytes: some Sequence<UInt8>) -> String {
            CommodoreDirectory.display(bytes).trimmingCharacters(in: .whitespaces)
        }
    }

    struct PreparedFile {
        let name: String
        let kind: D64File.Kind
        let data: Data

        var blocks: Int { D64.blocks(for: data.count) }
    }

    static func prepare(_ files: [D64File]) throws -> [PreparedFile] {
        guard !files.isEmpty else { throw D64Error.emptySelection }
        guard files.count <= 144 else { throw D64Error.tooManyFiles }
        var remaining = dataBlocks
        var names = Set<String>()
        return try files.map { file in
            try Task.checkCancellation()
            guard remaining > 0 else { throw D64Error.diskFull }
            let data = try readFile(file.url, limit: remaining * 254 + 1)
            if file.kind == .program && data.count < 2 {
                throw D64Error.invalidPRG(file.url.lastPathComponent)
            }
            let sourceName = file.kind == .program && file.url.pathExtension.lowercased() == "prg"
                ? file.url.deletingPathExtension().lastPathComponent : file.url.lastPathComponent
            let prepared = PreparedFile(name: uniqueName(sourceName, used: &names), kind: file.kind, data: data)
            guard prepared.blocks <= remaining else { throw D64Error.diskFull }
            remaining -= prepared.blocks
            return prepared
        }
    }

    static func formatName(_ name: String) -> String {
        String(cleanName(name, fallback: "NEW DISK").prefix(16))
    }

    static func create(name: String, files: [D64File]) throws -> Data {
        try create(name: name, prepared: prepare(files))
    }

    static func createEmpty(name: String) throws -> Data {
        try create(name: name, prepared: [])
    }

    private static func create(name: String, prepared: [PreparedFile]) throws -> Data {
        var image = [UInt8](repeating: 0, count: imageSize)
        let bamOffset = Sector(track: 18, number: 0).offset
        for track in 1...35 {
            let count = sectorsPerTrack[track]
            let entry = bamOffset + track * 4
            image[entry] = UInt8(count)
            for number in 0..<count {
                image[entry + 1 + number / 8] |= UInt8(1 << (number % 8))
            }
        }

        func allocate(_ sector: Sector) {
            let entry = bamOffset + sector.track * 4
            image[entry] -= 1
            image[entry + 1 + sector.number / 8] &= ~UInt8(1 << (sector.number % 8))
        }

        allocate(Sector(track: 18, number: 0))
        image[bamOffset] = 18
        image[bamOffset + 1] = 1
        image[bamOffset + 2] = 0x41
        image.replaceSubrange((bamOffset + 0x90)..<(bamOffset + 0xA0), with: paddedName(formatName(name)))
        image.replaceSubrange((bamOffset + 0xA0)..<(bamOffset + 0xAB),
                              with: [0xA0, 0xA0, 0x30, 0x30, 0xA0, 0x32, 0x41, 0xA0, 0xA0, 0xA0, 0xA0])

        let directoryCount = max(1, (prepared.count + 7) / 8)
        for number in 1...directoryCount {
            let sector = Sector(track: 18, number: number)
            allocate(sector)
            image[sector.offset] = number == directoryCount ? 0 : 18
            image[sector.offset + 1] = number == directoryCount ? 0xFF : UInt8(number + 1)
        }

        let tracks = Array(stride(from: 17, through: 1, by: -1)) + Array(19...35)
        let dataSectors = tracks.flatMap { track in
            (0..<sectorsPerTrack[track]).map { Sector(track: track, number: $0) }
        }
        var nextSector = 0
        for (index, file) in prepared.enumerated() {
            try Task.checkCancellation()
            let data = file.data
            let blockCount = file.blocks

            let first = dataSectors[nextSector]
            for block in 0..<blockCount {
                let sector = dataSectors[nextSector + block]
                allocate(sector)
                let start = block * 254
                let end = min(data.count, start + 254)
                if block + 1 == blockCount {
                    image[sector.offset + 1] = UInt8(end - start + 1)
                } else {
                    let following = dataSectors[nextSector + block + 1]
                    image[sector.offset] = UInt8(following.track)
                    image[sector.offset + 1] = UInt8(following.number)
                }
                image.replaceSubrange((sector.offset + 2)..<(sector.offset + 2 + end - start), with: data[start..<end])
            }
            nextSector += blockCount

            let entry = Sector(track: 18, number: 1 + index / 8).offset + 2 + (index % 8) * 32
            image[entry] = file.kind.rawValue
            image[entry + 1] = UInt8(first.track)
            image[entry + 2] = UInt8(first.number)
            image.replaceSubrange((entry + 3)..<(entry + 19), with: paddedName(file.name))
            image[entry + 28] = UInt8(blockCount & 0xFF)
            image[entry + 29] = UInt8(blockCount >> 8)
        }
        return Data(image)
    }

    private static func readFile(_ url: URL, limit: Int) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw D64Error.invalidFile(url.lastPathComponent)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count < limit {
            guard let chunk = try handle.read(upToCount: limit - data.count), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        return data
    }

    private static func cleanName(_ value: String, fallback: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .-".utf8)
        let folded = value.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let bytes = folded.uppercased().utf8.map { allowed.contains($0) ? $0 : 0x2D }
        let cleaned = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? fallback : cleaned
    }

    private static func paddedName(_ name: String) -> [UInt8] {
        let bytes = Array(name.utf8.prefix(16))
        return bytes + Array(repeating: 0xA0, count: 16 - bytes.count)
    }

    private static func uniqueName(_ name: String, used: inout Set<String>) -> String {
        let cleaned = cleanName(name, fallback: "FILE")
        var candidate = String(cleaned.prefix(16))
        var number = 2
        while !used.insert(candidate).inserted {
            let suffix = "-\(number)"
            candidate = String(cleaned.prefix(16 - suffix.count)) + suffix
            number += 1
        }
        return candidate
    }
}
