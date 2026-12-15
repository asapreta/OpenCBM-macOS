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
    @State private var operationTitle: String?
    @State private var operationProgress: Double?
    @State private var dropTargeted = false
    @State private var showsFormat = false
    @State private var showsCleaning = false
    @State private var pendingFiles: [URL]?
    @State private var canCancel = true
    private var busy: Bool { operationTitle != nil }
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
            if let operationTitle {
                HStack {
                    Text(operationTitle)
                    if let operationProgress {
                        ProgressView(value: operationProgress).progressViewStyle(.linear)
                        Text(operationProgress, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    if canCancel { Button("Cancel") { operation?.cancel() } }
                }
            }
            HSplitView {
                macFiles.frame(minWidth: 300)
                commodoreFiles.frame(minWidth: 300)
            }
            GroupBox("Operation log") { ScrollView { Text(log).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 85) }
            HStack { Circle().fill(failed ? Color.red : (drives.isEmpty ? Color.gray : Color.green)).frame(width: 9, height: 9); Text(failed ? "Operation failed" : (drives.isEmpty ? "No drive detected" : "Drive detected")); Spacer(); Text("0.2.2 development").foregroundStyle(.secondary) }.font(.caption)
        }
        .padding(18)
        .background(classic ? beige : Color(nsColor: .windowBackgroundColor))
        .onAppear { openFolder(folder) }
        .onDisappear { operation?.cancel() }
        .sheet(isPresented: Binding(
            get: { composer != nil },
            set: { if !$0 { composer = nil } }
        )) {
            D64Composer(
                initialFiles: composer ?? [], startingFolder: folder,
                drive: d64Drive?.id, didRequestCopy: copyFilesToDisk
            ) { saved in
                log = "Created \(saved.lastPathComponent)."
                if saved.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                    openFolder(folder)
                }
            }
        }
        .sheet(isPresented: $showsFormat) {
            if let drive = d64Drive {
                FormatDiskSheet(drive: drive.id) { name, id in
                    showsFormat = false
                    formatDisk(drive: drive.id, name: name, id: id)
                }
            }
        }
        .alert("Run the head-cleaning cycle?", isPresented: $showsCleaning) {
            Button("Run cycle") { cleanDriveHead() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove the data floppy and insert a cleaning disk. Follow the cleaning kit’s instructions. The spindle will stop automatically.")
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
                Button("Use selected files…") { offerFiles(selectedLocalFiles) }
                    .disabled(selectedLocalFiles.isEmpty || selectedLocalFiles.contains(where: isD64))
                Button("Review file types…") { openComposer(selectedLocalFiles) }
                    .disabled(selectedLocalFiles.isEmpty || selectedLocalFiles.contains(where: isD64))
                Divider()
                Button("Clean drive head…") { showsCleaning = true }
                    .disabled(cleaningDrive == nil)
                Button("Format disk…") { showsFormat = true }
                    .disabled(d64Drive == nil)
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
        guard d64Drive != nil else { return }
        if selectedLocalFiles.count == 1, let url = selectedLocalFiles.first, isD64(url) {
            prepareDiskWrite(url)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [d64Type]
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prepareDiskWrite(url)
    }

    private func prepareDiskWrite(_ url: URL) {
        guard let drive = d64Drive else { return }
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
        startOperation(writing ? "Writing disk…" : "Reading disk…", failureNote: warning) {
            if writing { directory = "Read the directory again after writing." }
            let (result, data) = try await Bridge.transfer(
                adapter: adapter, drive: drive, imageToWrite: imageToWrite
            ) { output in
                if let progress = Bridge.diskProgress(output) { updateProgress(progress) }
            }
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
                await refreshDiskDirectory(adapter: adapter, drive: drive)
            }
        }
    }

    private var commodoreFiles: some View {
        VStack(alignment: .leading) {
            Label("Commodore directory", systemImage: "externaldrive")
            ScrollView {
                Text(directory).font(.system(.body, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .foregroundColor(classic ? Color(red: 0.75, green: 0.69, blue: 0.98) : .primary)
                    .textSelection(.enabled)
            }
            .background(classic ? Color(red: 0.24, green: 0.21, blue: 0.51) : Color(nsColor: .textBackgroundColor))
            .cornerRadius(6)
            .overlay {
                if dropTargeted && !busy {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.json.identifier], isTargeted: $dropTargeted, perform: acceptDrop)
            Text("Drag Mac files here to choose what to do with them.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("Use selected files", isPresented: Binding(
            get: { pendingFiles != nil },
            set: { if !$0 { pendingFiles = nil } }
        ), titleVisibility: .visible, presenting: pendingFiles) { urls in
            Button("Save as D64…") { saveFilesAsD64(urls) }
            if let drive = d64Drive {
                Button("Copy to drive \(drive.id)") { copySelectedFiles(urls) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { urls in
            Text("\(urls.count) selected. Choose where to save them.")
        }
    }

    private func offerFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !urls.contains(where: isD64) else { return }
        pendingFiles = urls
    }

    private func saveFilesAsD64(_ urls: [URL]) {
        let panel = diskSavePanel(name: "disk.d64", folder: folder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let image = try D64.create(
                name: url.deletingPathExtension().lastPathComponent,
                files: urls.map { D64File(url: $0) }
            )
            try image.write(to: url, options: .atomic)
            failed = false
            log = "Created \(url.lastPathComponent)."
            if url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                openFolder(folder)
            }
        } catch {
            failed = true
            log = error.localizedDescription
        }
    }

    private func copySelectedFiles(_ urls: [URL]) {
        do {
            copyFilesToDisk(try D64.prepare(urls.map { D64File(url: $0) }))
        } catch {
            failed = true
            log = error.localizedDescription
        }
    }

    private func isD64(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "d64"
    }

    private func openComposer(_ urls: [URL]) {
        let loose = urls.filter { !isD64($0) }
        guard urls.isEmpty || !loose.isEmpty else {
            log = "Select loose files to create a D64. Use Write disk to write an existing image."
            return
        }
        composer = loose.map { D64File(url: $0) }
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !busy, let provider = providers.first else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.json.identifier) { data, _ in
            guard let data, let urls = try? JSONDecoder().decode([URL].self, from: data) else { return }
            Task { @MainActor in
                guard !busy, composer == nil, !showsFormat, !showsCleaning,
                      pendingWrite == nil, pendingFiles == nil else { return }
                let local = files.filter { urls.contains($0) && !isFolder($0) }
                guard !local.isEmpty else { return }
                selectedFiles = Set(local)
                if local.count == 1, let first = local.first, isD64(first) {
                    if d64Drive == nil {
                        log = "Detect and select a compatible drive before writing a D64."
                    } else {
                        prepareDiskWrite(first)
                    }
                } else if local.contains(where: isD64) {
                    log = "Drag one D64 image or a selection of loose files."
                } else {
                    offerFiles(local)
                }
            }
        }
        return true
    }

    private func copyFilesToDisk(_ files: [D64.PreparedFile]) {
        guard let drive = d64Drive else { return }
        let currentAdapter = adapter
        startOperation("Copying files…", initialProgress: 0,
                       failureNote: "Files copied before the interruption remain on the floppy.") {
            directory = "Read the directory again after copying files."
            for (index, file) in files.enumerated() {
                try Task.checkCancellation()
                operationTitle = "Copying \(index + 1) of \(files.count)…"
                let result = try await Bridge.copyFile(file, adapter: currentAdapter, drive: drive.id)
                guard Bridge.driveCommandSucceeded(result) else {
                    failed = true
                    log = "Copied \(index) of \(files.count) files. \(file.name) failed.\n" + result.output
                    await refreshDiskDirectory(adapter: currentAdapter, drive: drive.id)
                    return
                }
                updateProgress(Double(index + 1) / Double(files.count))
                log = "Copied \(index + 1) of \(files.count) files."
            }
            await refreshDiskDirectory(adapter: currentAdapter, drive: drive.id)
        }
    }

    private func formatDisk(drive: Int, name: String, id: String) {
        let currentAdapter = adapter
        startOperation("Formatting disk…", failureNote: "The floppy may have been partially formatted.") {
            directory = "Read the directory again after formatting."
            let result = try await Bridge.run(
                adapter: currentAdapter, arguments: ["--progress", "--verify", "--status", String(drive), "\(name),\(id)"],
                tool: "cbmformat", timeout: 180
            ) { output in
                if let progress = Bridge.formatProgress(output) { updateProgress(progress) }
            }
            if Bridge.driveCommandSucceeded(result), Bridge.formatProgress(result.output) == 1 {
                log = "Formatted 35 tracks on drive \(drive)."
                await refreshDiskDirectory(adapter: currentAdapter, drive: drive)
            } else {
                failed = true
                log = "Formatting did not complete.\n" + result.output
            }
        }
    }

    private var cleaningDrive: Drive? {
        guard let drive = d64Drive, drive.name.contains("1541"),
              Bundle.main.url(forResource: "clean-head", withExtension: "bin") != nil else { return nil }
        return drive
    }

    private func cleanDriveHead() {
        guard let drive = cleaningDrive,
              let program = Bundle.main.url(forResource: "clean-head", withExtension: "bin") else { return }
        let currentAdapter = adapter
        startOperation("Running cleaning cycle…", cancellable: false) {
            try await Bridge.cleanHead(adapter: currentAdapter, drive: drive.id, program: program)
            log = "Cleaning cycle finished on drive \(drive.id)."
        }
    }

    private func refreshDiskDirectory(adapter: String, drive: Int) async {
        if let result = try? await Bridge.run(adapter: adapter, arguments: ["dir", String(drive)]),
           result.status == 0 {
            directory = result.output
        }
    }

    private func updateProgress(_ value: Double) {
        operationProgress = max(operationProgress ?? 0, value)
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
                    Label(url.lastPathComponent, systemImage: isD64(url) ? "opticaldisc" : "doc")
                        .tag(url)
                        .onDrag {
                            let urls = selectedFiles.contains(url) ? selectedLocalFiles : [url]
                            let data = (try? JSONEncoder().encode(urls)) ?? Data()
                            return NSItemProvider(item: data as NSData, typeIdentifier: UTType.json.identifier)
                        }
                }
            }
            if !selectedLocalFiles.isEmpty {
                HStack {
                    Text("\(selectedLocalFiles.count) selected").font(.caption)
                    Spacer()
                    if selectedLocalFiles.count == 1, let image = selectedLocalFiles.first, isD64(image) {
                        Button("Write D64…") { prepareDiskWrite(image) }.disabled(d64Drive == nil)
                    } else if !selectedLocalFiles.contains(where: isD64) {
                        Button("Use selected files…") { offerFiles(selectedLocalFiles) }
                    } else {
                        Text("Select one D64 or loose files.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(busy)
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
        let title = detection ? "Detecting drives…" : (listing ? "Reading directory…" : (reset ? "Resetting bus…" : "Querying drive…"))
        startOperation(title) {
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

    private func startOperation(_ title: String, initialProgress: Double? = nil, failureNote: String? = nil,
                                cancellable: Bool = true, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        operationTitle = title
        operationProgress = initialProgress
        canCancel = cancellable
        failed = false
        operation = Task { @MainActor in
            defer {
                operationTitle = nil
                operationProgress = nil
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
