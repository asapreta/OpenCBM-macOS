import Foundation

struct CommodoreDirectory {
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let petName: [UInt8]
        let readArgument: String?
        let kind: String
        let blocks: Int

        var macName: String {
            let filtered = name.map { "/:\\".contains($0) || $0.isWhitespace && $0 != " " ? "_" : String($0) }.joined()
            let stem = filtered.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            return (stem.isEmpty ? "FILE" : stem) + "." + kind.lowercased()
        }
    }

    let text: String
    let heading: String?
    let entries: [Entry]

    init(heading: String, entries: [Entry]) {
        self.heading = heading
        self.entries = entries
        text = heading
    }

    init(raw: Data) {
        text = raw.split(separator: 10).map { Self.display($0) }.joined(separator: "\n")
        var heading: String?
        var entries: [Entry] = []
        for line in raw.split(separator: 10) {
            guard let start = line.firstIndex(of: 34), let end = line.lastIndex(of: 34), end > start,
                  let blocks = Int(String(decoding: line.prefix(upTo: start), as: UTF8.self)
                    .trimmingCharacters(in: .whitespaces)) else { continue }
            let nameBytes = Array(line[line.index(after: start)..<end])
            let suffix = Self.display(line.suffix(from: line.index(after: end)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let kind = String(suffix.trimmingCharacters(in: CharacterSet(charactersIn: "* ")).prefix(3))
            guard ["PRG", "SEQ", "USR", "REL", "DEL"].contains(kind) else {
                if blocks == 0 && heading == nil {
                    let title = Self.display(nameBytes).trimmingCharacters(in: .whitespaces)
                    heading = suffix.isEmpty ? title : "\(title)  \(suffix)"
                }
                continue
            }
            let name = Self.display(nameBytes)
            let supported = ["PRG", "SEQ", "USR"].contains(kind) && !suffix.hasPrefix("*")
            let argument = supported ? Self.argument(nameBytes) : nil
            entries.append(Entry(name: name, petName: nameBytes, readArgument: argument, kind: kind, blocks: blocks))
        }
        self.heading = heading
        self.entries = entries
    }

    func canCopy(_ entry: Entry) -> Bool {
        entry.readArgument != nil && entries.filter { $0.petName == entry.petName }.count == 1
    }

    static func display(_ bytes: some Sequence<UInt8>) -> String {
        String(decoding: bytes.map { byte in
            switch byte {
            case 0xc1...0xda: return byte - 0x80
            case 0xa0, 0x0d: return 0x20
            case 0x20...0x5e, 0x61...0x7e: return byte
            default: return 0x2e
            }
        }, as: UTF8.self).uppercased()
    }

    private static func argument(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty, bytes.count <= 16 else { return nil }
        var ascii: [UInt8] = []
        for byte in bytes {
            switch byte {
            case 0x41...0x5a: ascii.append(byte + 0x20)
            case 0xc1...0xda: ascii.append(byte - 0x80)
            case 0x20...0x5a where ![0x22, 0x24, 0x2a, 0x2c, 0x3a, 0x3f, 0x40].contains(byte):
                ascii.append(byte)
            default: return nil
            }
        }
        return String(decoding: ascii, as: UTF8.self)
    }
}
