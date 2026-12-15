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
    case invalidImage, sectorErrors

    var errorDescription: String? {
        switch self {
        case .emptySelection: return "Add at least one file to create a D64."
        case .tooManyFiles: return "A 35-track D64 has room for 144 directory entries."
        case .diskFull: return "The selected files exceed the 664 file blocks on a 35-track D64."
        case .invalidFile(let name): return "\(name) is not a regular file."
        case .invalidPRG(let name): return "\(name) is too short to contain a PRG load address."
        case .invalidImage: return "Select a standard 35-track D64 (174,848 bytes, or 175,531 with an error map)."
        case .sectorErrors: return "The D64 contains sector errors."
        }
    }
}

enum D64 {
    static let blockCount = 683
    static let imageSize = blockCount * 256
    private static let sectorsPerTrack = [0]
        + Array(repeating: 21, count: 17) + Array(repeating: 19, count: 7)
        + Array(repeating: 18, count: 6) + Array(repeating: 17, count: 5)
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

    static func create(name: String, files: [D64File]) throws -> Data {
        guard !files.isEmpty else { throw D64Error.emptySelection }
        guard files.count <= 144 else { throw D64Error.tooManyFiles }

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
        image.replaceSubrange((bamOffset + 0x90)..<(bamOffset + 0xA0), with: paddedName(cleanName(name, fallback: "NEW DISK")))
        image.replaceSubrange((bamOffset + 0xA0)..<(bamOffset + 0xAB),
                              with: [0xA0, 0xA0, 0x30, 0x30, 0xA0, 0x32, 0x41, 0xA0, 0xA0, 0xA0, 0xA0])

        let directoryCount = (files.count + 7) / 8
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
        var filenames = Set<String>()

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let remaining = dataSectors.count - nextSector
            guard remaining > 0 else { throw D64Error.diskFull }
            let data = try readFile(file.url, limit: remaining * 254 + 1)
            let blockCount = max(1, (data.count + 253) / 254)
            guard blockCount <= remaining else { throw D64Error.diskFull }
            if file.kind == .program && data.count < 2 {
                throw D64Error.invalidPRG(file.url.lastPathComponent)
            }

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
            let sourceName = file.kind == .program && file.url.pathExtension.lowercased() == "prg"
                ? file.url.deletingPathExtension().lastPathComponent : file.url.lastPathComponent
            let name = uniqueName(sourceName, used: &filenames)
            image.replaceSubrange((entry + 3)..<(entry + 19), with: paddedName(name))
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
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ._-".utf8)
        let folded = value.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let bytes = folded.uppercased().utf8.map { allowed.contains($0) ? $0 : 0x5F }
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
