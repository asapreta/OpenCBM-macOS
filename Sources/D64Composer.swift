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
    let didSave: (URL) -> Void

    init(initialFiles: [D64File], startingFolder: URL, didSave: @escaping (URL) -> Void) {
        _files = State(initialValue: initialFiles)
        _folder = State(initialValue: startingFolder)
        self.didSave = didSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create D64").font(.headline)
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
                Button("Save D64…", action: save).keyboardShortcut(.defaultAction)
                    .disabled(files.isEmpty)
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
        for url in panel.urls where included.insert(url.standardizedFileURL).inserted {
            files.append(D64File(url: url))
        }
        if let first = panel.urls.first { folder = first.deletingLastPathComponent() }
        error = nil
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
