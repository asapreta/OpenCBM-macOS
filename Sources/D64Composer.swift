import SwiftUI
import AppKit
import UniformTypeIdentifiers

let d64Type = UTType(filenameExtension: "d64") ?? .data

@MainActor
func diskSavePanel(name: String, folder: URL) -> NSSavePanel {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [d64Type]
    panel.nameFieldStringValue = name
    panel.directoryURL = folder
    panel.canCreateDirectories = true
    return panel
}

struct D64Composer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var diskName = "NEW DISK"
    @State private var files: [D64File]
    @State private var selected = Set<D64File.ID>()
    @State private var folder: URL
    @State private var error: String?
    let drive: Int?
    let didRequestCopy: ([D64.PreparedFile]) -> Void
    let didSave: (URL) -> Void

    init(initialFiles: [D64File], startingFolder: URL, drive: Int?,
         didRequestCopy: @escaping ([D64.PreparedFile]) -> Void, didSave: @escaping (URL) -> Void) {
        _files = State(initialValue: initialFiles)
        _folder = State(initialValue: startingFolder)
        self.drive = drive
        self.didRequestCopy = didRequestCopy
        self.didSave = didSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Selected files").font(.headline)
            TextField("Disk name", text: $diskName)
            List(selection: $selected) {
                ForEach($files) { $file in
                    HStack {
                        Text(file.url.lastPathComponent).lineLimit(1).help(file.url.path)
                        Spacer()
                        Picker("Commodore file type", selection: $file.kind) {
                            ForEach(D64File.Kind.allCases, id: \.self) { kind in
                                Text(kind.label).tag(kind)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .tag(file.id)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
            HStack {
                Button("Add files…", action: addFiles)
                Button("Remove") {
                    files.removeAll { selected.contains($0.id) }
                    selected.removeAll()
                }
                .disabled(selected.isEmpty)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create D64…", action: save).disabled(files.isEmpty)
                if let drive {
                    Button("Copy to drive \(drive)", action: copy).disabled(files.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 540, minHeight: 350)
    }

    private func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = folder
        guard panel.runModal() == .OK else { return }
        var included = Set(files.map { $0.url.standardizedFileURL })
        for url in panel.urls where url.pathExtension.lowercased() != "d64"
            && included.insert(url.standardizedFileURL).inserted {
            files.append(D64File(url: url))
        }
        if let first = panel.urls.first { folder = first.deletingLastPathComponent() }
        error = nil
    }

    private func copy() {
        do {
            let prepared = try D64.prepare(files)
            dismiss()
            didRequestCopy(prepared)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() {
        do {
            let image = try D64.create(name: diskName, files: files)
            let panel = diskSavePanel(name: "disk.d64", folder: folder)
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try image.write(to: url, options: .atomic)
            didSave(url)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}


struct FormatDiskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = "NEW DISK"
    @State private var id = "00"
    let drive: Int
    let format: (String, String) -> Void

    private var validID: Bool {
        id.utf8.count == 2 && id.uppercased().utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Format floppy in drive \(drive)?").font(.headline)
            Text("Formatting erases every file on the floppy. The drive will verify each track.")
            TextField("Disk name", text: $name)
            TextField("Disk ID (two letters or digits)", text: $id)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Erase and format", role: .destructive) {
                    format(D64.formatName(name), id.uppercased())
                }
                .disabled(!validID)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

struct WriteDiskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var format = false
    @State private var verify = false
    let name: String
    let drive: Int
    let write: (Bool, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Write \(name) to drive \(drive)?").font(.headline)
            Text("Insert an already formatted floppy, or choose to format it first. Writing replaces the contents of the floppy.")
            Toggle("Format the floppy before writing", isOn: $format).toggleStyle(.checkbox)
            Toggle("Verify the floppy after writing", isOn: $verify).toggleStyle(.checkbox)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(format ? "Erase, format and write" : "Overwrite floppy", role: .destructive) {
                    write(format, verify)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
