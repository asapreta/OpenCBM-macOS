import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main struct OpenCBMApp: App {
    @AppStorage("appearance") private var appearance = "System"
    var body: some Scene {
        Window("OpenCBM", id: "main") { MainView(appearance: $appearance).preferredColorScheme(appearance == "Dark" ? .dark : (appearance == "System" ? nil : .light)).frame(minWidth: 860, minHeight: 600) }
        .defaultSize(width: 1120, height: 760)
        Settings { Picker("Appearance", selection: $appearance) { ForEach(["System", "Light", "Dark", "1541 Classic"], id: \.self) { Text($0) } }.padding(30).frame(width: 360) }
    }
}
struct MainView: View {
    @Binding var appearance: String
    @State private var adapter = "xum1541"
    @State private var drives: [Drive] = []
    @State private var selected = 8
    @State private var busy = false
    @State private var failed = false
    @State private var operation: Task<Void, Never>?
    @State private var confirmsReset = false
    @State private var directory = "No directory loaded."
    @State private var log = "Ready to detect devices."
    @State private var folder = FileManager.default.homeDirectoryForCurrentUser
    @State private var files: [URL] = []
    @State private var folderError: String?
    @State private var selectedFiles = Set<URL>()
    @State private var composer: [D64File]?
    @State private var pendingWrite: DiskWrite?

    private struct DiskWrite {
        let name: String
        let data: Data
        let drive: Int
        let adapter: String
    }

    private var d64Drive: Drive? {
        drives.first { drive in
            drive.id == selected && (8...11).contains(drive.id)
                && ["1541", "1570", "1571"].contains { drive.name.contains($0) }
        }
    }

    private var selectedLocalFiles: [URL] {
        files.filter { selectedFiles.contains($0) && !isFolder($0) }
    }
    var classic: Bool { appearance == "1541 Classic" }
    var beige: Color { Color(red: 0.91, green: 0.87, blue: 0.80) }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading) { Text("OpenCBM").font(.system(size: 34, weight: .bold, design: classic ? .monospaced : .default)); Text(classic ? "1541 CLASSIC" : "Commodore disk management").font(.headline); Text("USB • XUM1541 / XU1541").foregroundStyle(.secondary) }
                Spacer()
                if classic { DriveArt(connected: !drives.isEmpty, active: busy, failed: failed).frame(width: 310, height: 130) }
            }
            HStack {
                Picker("Adapter", selection: $adapter) { Text("XUM1541 / ZoomFloppy").tag("xum1541"); Text("XU1541").tag("xu1541") }.onChange(of: adapter) { _ in drives = []; directory = "Detect devices first." }
                Picker("Drive", selection: $selected) { if drives.isEmpty { Text("No drive").tag(8) }; ForEach(drives) { Text("\($0.id): \($0.name)").tag($0.id) } }
                    .onChange(of: selected) { _ in directory = "No directory loaded." }
                Spacer(); Picker("Theme", selection: $appearance) { ForEach(["System", "Light", "Dark", "1541 Classic"], id: \.self) { Text($0) } }.frame(width: 210)
            }.disabled(busy)
            diskToolbar
            if busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Working…")
                    Spacer()
                    Button("Cancel") { operation?.cancel() }
                }
            }
            HSplitView {
                macFiles.frame(minWidth: 300)
                VStack(alignment: .leading) {
                    Label("Commodore directory", systemImage: "externaldrive")
                    ScrollView { Text(directory).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(12).foregroundColor(classic ? Color(red: 0.75, green: 0.69, blue: 0.98) : .primary).textSelection(.enabled) }.background(classic ? Color(red: 0.24, green: 0.21, blue: 0.51) : Color(nsColor: .textBackgroundColor)).cornerRadius(6)
                }.frame(minWidth: 300)
            }
            GroupBox("Operation log") { ScrollView { Text(log).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 85) }
            HStack { Circle().fill(failed ? Color.red : (drives.isEmpty ? Color.gray : Color.green)).frame(width: 9, height: 9); Text(busy ? "Working…" : (failed ? "Operation failed" : (drives.isEmpty ? "No drive detected" : "Drive detected"))); Spacer(); Text("0.2 development").foregroundStyle(.secondary) }.font(.caption)
        }
        .padding(18)
        .background(classic ? beige : Color(nsColor: .windowBackgroundColor))
        .onAppear { openFolder(folder) }
        .onDisappear { operation?.cancel() }
        .sheet(isPresented: Binding(
            get: { composer != nil },
            set: { if !$0 { composer = nil } }
        )) {
            D64Composer(initialFiles: composer ?? [], startingFolder: folder) { saved in
                log = "Created \(saved.lastPathComponent)."
                if saved.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                    openFolder(folder)
                }
            }
        }
        .confirmationDialog("Overwrite the floppy disk?", isPresented: Binding(
            get: { pendingWrite != nil },
            set: { if !$0 { pendingWrite = nil } }
        ), titleVisibility: .visible, presenting: pendingWrite) { write in
            Button("Overwrite disk in drive \(write.drive)", role: .destructive) {
                pendingWrite = nil
                transferDisk(drive: write.drive, adapter: write.adapter, imageToWrite: write.data)
            }
            Button("Cancel", role: .cancel) { pendingWrite = nil }
        } message: { write in
            Text("\(write.name) will replace the contents of the floppy in drive \(write.drive).")
        }
        .alert("Reset the IEC bus?", isPresented: $confirmsReset) {
            Button("Reset") { execute(["reset"], reset: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This resets all devices on the selected adapter’s IEC bus. Save any work on connected devices first.")
        }
    }
    private var diskToolbar: some View {
        HStack {
            Button { execute(["detect"], detection: true) } label: {
                toolbarLabel("Detect", icon: "arrow.clockwise")
            }
            Button { execute(["dir", String(selected)], listing: true) } label: {
                toolbarLabel("Directory", icon: "list.bullet")
            }
            .disabled(drives.isEmpty)
            Button(action: readDisk) {
                toolbarLabel("Read disk", icon: "square.and.arrow.down")
            }
            .disabled(d64Drive == nil)
            .help("Read a 35-track D64 from a compatible drive at address 8–11")
            Button(action: chooseDiskToWrite) {
                toolbarLabel("Write disk", icon: "square.and.arrow.up")
            }
            .disabled(d64Drive == nil)
            .help("Write a 35-track D64 to a compatible drive at address 8–11")
            Menu {
                Button("Create D64…") {
                    composer = selectedLocalFiles.map { D64File(url: $0) }
                }
                Divider()
                Button("Identify drive") { execute(["identify", String(selected)]) }
                    .disabled(drives.isEmpty)
                Button("Drive status") { execute(["status", String(selected)]) }
                    .disabled(drives.isEmpty)
                Button("Reset IEC bus…") { confirmsReset = true }
            } label: {
                toolbarLabel("Tools", icon: "slider.horizontal.3")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Divider() }
    }

    private func toolbarLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 17))
            Text(title).font(.caption)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    private func readDisk() {
        guard let drive = d64Drive else { return }
        let panel = diskSavePanel(name: "disk-\(drive.id).d64", folder: folder)
        if panel.runModal() == .OK, let url = panel.url {
            transferDisk(drive: drive.id, adapter: adapter, destination: url)
        }
    }

    private func chooseDiskToWrite() {
        guard let drive = d64Drive else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [d64Type]
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try D64.imageForWriting(at: url)
            pendingWrite = DiskWrite(name: url.lastPathComponent, data: data, drive: drive.id, adapter: adapter)
        } catch {
            failed = true
            log = error.localizedDescription
        }
    }

    private func transferDisk(drive: Int, adapter: String, imageToWrite: Data? = nil, destination: URL? = nil) {
        let writing = imageToWrite != nil
        let warning = writing ? "The floppy may have been partially overwritten." : nil
        startOperation(failureNote: warning) {
            if writing { directory = "Read the directory again after writing." }
            let (result, data) = try await Bridge.transfer(adapter: adapter, drive: drive, imageToWrite: imageToWrite)
            guard Bridge.fullDiskCopied(result) else {
                failed = true
                log = "Disk transfer did not copy all 683 blocks.\n" + result.output
                if let warning { log += "\n" + warning }
                return
            }
            if let destination, let data {
                try data.write(to: destination, options: .atomic)
                log = "Read 683 blocks into \(destination.lastPathComponent)."
                if destination.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                    openFolder(folder)
                }
            } else if writing {
                log = "Wrote 683 blocks to drive \(drive)."
            }
        }
    }

    private var parentFolder: URL? {
        let current = folder.standardizedFileURL
        guard current.pathComponents.count > 1 else { return nil }
        return current.deletingLastPathComponent()
    }

    private var macFiles: some View {
        VStack(alignment: .leading) {
            HStack {
                Label("Mac files", systemImage: "folder")
                Spacer()
                Button {
                    if let parentFolder { openFolder(parentFolder) }
                } label: {
                    Label("Up", systemImage: "arrow.up")
                }
                .disabled(parentFolder == nil)
                .help("Open the parent folder")

                Button("Choose folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.directoryURL = folder
                    if panel.runModal() == .OK, let chosen = panel.url {
                        openFolder(chosen)
                    }
                }
            }
            Text(folder.path).font(.caption).lineLimit(1).truncationMode(.middle)
            if let folderError {
                Text(folderError).font(.caption).foregroundStyle(.secondary)
            }
            List(files, id: \.self, selection: $selectedFiles) { url in
                if isFolder(url) {
                    Button {
                        openFolder(url)
                    } label: {
                        Label(url.lastPathComponent, systemImage: "folder")
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(url.lastPathComponent).tag(url)
                }
            }
        }
    }

    private func isFolder(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            && directory.boolValue
    }

    private func openFolder(_ url: URL) {
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
            files = entries.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            if folder != url { selectedFiles.removeAll() }
            folder = url
            folderError = nil
        } catch {
            folderError = error.localizedDescription
        }
    }

    private func execute(_ args: [String], detection: Bool = false, listing: Bool = false, reset: Bool = false) {
        let currentAdapter = adapter
        startOperation {
            if detection {
                drives = []
                directory = "No directory loaded."
            }
            let result = try await Bridge.run(adapter: currentAdapter, arguments: args)
            try Task.checkCancellation()
            let emptyScan = detection && result.status == 1
                && result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            failed = result.status != 0 && !emptyScan
            log = result.output.isEmpty && failed
                ? "OpenCBM exited with status \(result.status)." : result.output
            guard !failed else { return }
            if detection {
                drives = Bridge.drives(result.output)
                selected = drives.first?.id ?? 8
                if drives.isEmpty && log.isEmpty { log = "No IEC drives detected." }
            }
            if listing { directory = result.output }
            if reset {
                drives = []
                directory = "Detect devices after reset."
                if log.isEmpty { log = "IEC bus reset." }
            }
        }
    }

    private func startOperation(failureNote: String? = nil, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failed = false
        operation = Task { @MainActor in
            defer {
                busy = false
                operation = nil
            }
            do {
                try await action()
            } catch is CancellationError {
                log = "Operation cancelled."
                if let failureNote { log += "\n" + failureNote }
            } catch {
                failed = true
                log = error.localizedDescription
                if let failureNote { log += "\n" + failureNote }
            }
        }
    }

}
struct DriveArt: View {
    let connected: Bool; let active: Bool; let failed: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: !active && !failed)) { context in
            GeometryReader { g in
                let scale = min(g.size.width / 1344, g.size.height / 756)
                let w = 1344 * scale; let h = 756 * scale
                ZStack {
                    if let url = Bundle.main.resourceURL?.appendingPathComponent("1541.png"), let image = NSImage(contentsOf: url) { Image(nsImage: image).resizable().frame(width: w, height: h) }
                    Circle().fill(connected ? Color.green.opacity(0.12) : Color(red: 0.09, green: 0.19, blue: 0.08)).frame(width: 31 * scale).position(x: 153 * scale, y: 519 * scale)
                    let lit = (active || failed) && Int(context.date.timeIntervalSinceReferenceDate * (failed ? 4 : 7)) % 2 == 0
                    Circle().fill(lit ? Color.red.opacity(0.12) : Color(red: 0.22, green: 0.06, blue: 0.04)).frame(width: 31 * scale).position(x: 365 * scale, y: 519 * scale)
                }.frame(width: w, height: h).position(x: g.size.width / 2, y: g.size.height / 2)
            }
        }.accessibilityLabel("1541 illustration; virtual drive indicators")
    }
}
