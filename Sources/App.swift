import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum OpenCBMAppearance {
    static let classic = "1541 Classic"
    static let centerKeys = "1541 Classic · Center Keys"
    static let rightKeys = "1541 Classic · Right Keys"
    static let options = ["System", "Light", "Dark", classic, centerKeys, rightKeys]
}

@main struct OpenCBMApp: App {
    @AppStorage("appearance") private var appearance = "System"
    @AppStorage("showDiskMosaic") private var showDiskMosaic = true

    var body: some Scene {
        Window("OpenCBM", id: "main") {
            MainView(appearance: $appearance, showDiskMosaic: showDiskMosaic)
                .preferredColorScheme(appearance == "Dark" ? .dark : (appearance == "System" ? nil : .light))
                .frame(minWidth: 860, minHeight: 760)
        }
        .defaultSize(width: 1120, height: 820)

        Settings {
            Form {
                Picker("Appearance", selection: $appearance) {
                    ForEach(OpenCBMAppearance.options, id: \.self) { Text($0) }
                }
                Toggle("Show disk mosaic during operations", isOn: $showDiskMosaic)
            }
            .padding(24)
            .frame(width: 390)
        }
    }
}

struct MainView: View {
    @Binding var appearance: String
    let showDiskMosaic: Bool
    @State private var adapter = "xum1541"
    @State private var drives: [Drive] = []
    @State private var selected = 8
    @State private var operationTitle: String?
    @State private var operationProgress: Double?
    @State private var blockMapMode: DiskBlockMap.Mode?
    @State private var processedBlocks = 0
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
    @State private var mountedImage: MountedImage?
    @State private var diskListing: CommodoreDirectory?
    @State private var selectedDiskFiles = Set<UUID>()
    @State private var wantsDiskExport = false
    @State private var macDropTargeted = false

    private static let diskSelectionType = "org.opencbm.macos.disk-selection"

    @State private var log = "Ready to detect devices."
    @State private var folder = FileManager.default.homeDirectoryForCurrentUser
    @State private var files: [URL] = []
    @State private var fileSizes: [URL: Int] = [:]
    @Environment(\.colorScheme) private var colorScheme
    @State private var folderError: String?
    @State private var selectedFiles = Set<URL>()
    @State private var composer: [D64File]?
    @State private var pendingWrite: DiskWrite?

    private struct MountedImage {
        let url: URL
        let image: D64.Image
    }

    private struct DiskWrite: Identifiable {
        let id = UUID()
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
        let allowed = looseFiles
        return files.filter { selectedFiles.contains($0) && allowed.contains($0) }
    }
    private var looseFiles: Set<URL> { Set(fileSizes.keys.filter(D64.allowsLooseSelection)) }
    private var selectedBlocks: Int {
        selectedLocalFiles.compactMap { fileSizes[$0] }
            .reduce(0) { $0 + D64.blocks(for: $1) }
    }
    private var driveBlocks: Int? { d64Drive == nil ? nil : D64.freeBlocks(in: directory) }

    private var centerKeys: Bool { appearance == OpenCBMAppearance.centerKeys }
    private var rightKeys: Bool { appearance == OpenCBMAppearance.rightKeys }
    private var classic: Bool { appearance == OpenCBMAppearance.classic || centerKeys || rightKeys }
    private let commodoreScreen = Color(red: 0.24, green: 0.21, blue: 0.51)
    private let commodoreText = Color(red: 0.75, green: 0.69, blue: 0.98)
    private var panelBackground: Color {
        if classic { return Color(red: 0.76, green: 0.73, blue: 0.66) }
        if colorScheme == .light { return Color(white: 0.86) }
        return Color(nsColor: .windowBackgroundColor)
    }

    private let panelFooterHeight: CGFloat = 54
    private let panelHeaderHeight: CGFloat = 25
    private let panelSubtitleHeight: CGFloat = 22
    private let panelSpacing: CGFloat = 8
    private let classicKeyHeight: CGFloat = 91
    private let sideKeyCrop: CGFloat = 0.72
    private let sideKeyCount: CGFloat = 5
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                brandLogo
                DriveArt(model: drives.first { $0.id == selected }?.name, active: busy, failed: failed).frame(width: 310, height: 130)
            }
            HStack {
                Picker("Adapter", selection: $adapter) { Text("XUM1541 / ZoomFloppy").tag("xum1541"); Text("XU1541").tag("xu1541") }.onChange(of: adapter) { _ in drives = []; clearDiskListing("Detect devices first.") }
                Picker("Drive", selection: $selected) { if drives.isEmpty { Text("No drive").tag(8) }; ForEach(drives) { Text("\($0.id): \($0.name)").tag($0.id) } }
                    .onChange(of: selected) { _ in clearDiskListing("No directory loaded.") }
                Spacer(); Picker("Theme", selection: $appearance) { ForEach(OpenCBMAppearance.options, id: \.self) { Text($0) } }.frame(width: 275)
            }.disabled(busy)
            if !centerKeys && !rightKeys { diskToolbar() }
            mainFilePanes
            operationProgressRow
            operationLog
            statusFooter
        }
        .padding(18)
        .background(panelBackground)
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
        .sheet(item: $pendingWrite) { write in
            WriteDiskSheet(name: write.name, drive: write.drive) { format, verify in
                pendingWrite = nil
                transferDisk(drive: write.drive, adapter: write.adapter, imageToWrite: write.data,
                             formatFirst: format, verify: verify)
            }
        }
        .alert("Reset the IEC bus?", isPresented: $confirmsReset) {
            Button("Reset") { execute(["reset"], reset: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This resets all devices on the selected adapter’s IEC bus. Save any work on connected devices first.")
        }
    }
    @ViewBuilder
    private var mainFilePanes: some View {
        if centerKeys {
            HStack(alignment: .top, spacing: 12) {
                macFilePane.frame(minWidth: 300, maxWidth: .infinity)
                sideKeyColumn
                commodoreFiles.frame(minWidth: 300, maxWidth: .infinity)
            }
        } else {
            HStack(alignment: .top, spacing: rightKeys ? 12 : 0) {
                FilePaneSplit {
                    macFilePane
                } trailing: {
                    commodoreFiles.frame(minWidth: 300)
                }
                if rightKeys { sideKeyColumn }
            }
        }
    }

    private var sideKeyColumn: some View {
        GeometryReader { geometry in
            let top = panelHeaderHeight + panelSubtitleHeight + 2 * panelSpacing
            let bottom = panelFooterHeight + panelSpacing
            let available = max(0, geometry.size.height - top - bottom)
            let keysHeight = sideKeyCount * classicKeyHeight * sideKeyCrop
            let spacing = min(8, max(0, (available - keysHeight) / (sideKeyCount - 1)))

            Group {
                if available >= keysHeight {
                    diskToolbar(sideKeyHeight: classicKeyHeight, keySpacing: spacing)
                } else {
                    ScrollView(.vertical) {
                        diskToolbar(sideKeyHeight: classicKeyHeight, keySpacing: 4)
                    }
                }
            }
            .frame(width: geometry.size.width, height: available, alignment: .center)
            .padding(.top, top)
        }
        .frame(width: 126)
    }

    private var macFilePane: some View {
        macFiles
            .frame(minWidth: 300)
            .disabled(busy)
            .allowsHitTesting(!busy)
            .overlay {
                if macDropTargeted && !busy {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [Self.diskSelectionType], isTargeted: $macDropTargeted, perform: acceptDiskDrop)
            .confirmationDialog("Copy the floppy to Mac", isPresented: $wantsDiskExport, titleVisibility: .visible) {
                Button("Copy individual files") { copyDiskFilesToMac() }
                Button("Save whole disk as D64…") { readDisk() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Copy the selected files to the open Mac folder, or read the entire floppy into a D64 image.")
            }
    }

    private var brandLogo: some View {
        GeometryReader { geometry in
            if let image = bundledArtwork("opencbm-logo", extension: "webp") {
                let width = min(730, geometry.size.width / 0.94) * 0.8
                Image(nsImage: image)
                    .resizable()
                    .frame(width: width, height: width * 756 / 1344)
                    .position(x: width * 0.472, y: geometry.size.height / 2)
                    .accessibilityLabel("OpenCBM — Commodore 64 Disk Management")
            } else {
                Text("OpenCBM").font(.largeTitle.weight(.bold))
                    .frame(maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(height: 155.2)
        .clipped()
    }

    private var statusFooter: some View {
        ZStack {
            HStack {
                Circle()
                    .fill(failed ? Color.red : (drives.isEmpty ? Color.gray : Color.green))
                    .frame(width: 9, height: 9)
                Text(failed ? "Operation failed" : (drives.isEmpty ? "No drive detected" : "Drive detected"))
                Spacer()
                Text("0.2.14 development").foregroundStyle(.secondary)
            }
            Text(adapter == "xu1541" ? "USB • XU1541" : "USB • XUM1541 / ZoomFloppy")
                .foregroundStyle(.secondary)
                .help("Selected USB adapter")
        }
        .font(.caption)
    }

    private var operationProgressRow: some View {
        Group {
            if let operationTitle {
                HStack {
                    Text(operationTitle).lineLimit(1)
                    if let operationProgress {
                        ProgressView(value: operationProgress).progressViewStyle(.linear)
                        Text(operationProgress, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    if canCancel { Button("Cancel") { operation?.cancel() } }
                }
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 24)
    }

    private var operationLog: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Operation Log").font(.caption.weight(.semibold))
            ScrollView {
                Text(log).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 85)
        }
        .padding(10)
        .background(
            Color.white.opacity(colorScheme == .dark ? 0.075 : (classic ? 0.26 : 0.35)),
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    private func diskToolbar(sideKeyHeight: CGFloat? = nil, keySpacing: CGFloat = 4) -> some View {
        let layout = sideKeyHeight == nil
            ? AnyLayout(HStackLayout(spacing: 8))
            : AnyLayout(VStackLayout(spacing: keySpacing))
        return layout {
            Button { execute(["detect"], detection: true) } label: {
                toolbarLabel("Detect", icon: "arrow.clockwise", sideKeyHeight: sideKeyHeight)
            }
            Button(action: loadDirectory) {
                toolbarLabel("Directory", icon: "list.bullet", sideKeyHeight: sideKeyHeight)
            }
            .disabled(drives.isEmpty)
            Button(action: readDisk) {
                toolbarLabel("Read disk", icon: "square.and.arrow.down", sideKeyHeight: sideKeyHeight)
            }
            .disabled(d64Drive == nil)
            .help("Read a 35-track D64 from a compatible drive at address 8–11")
            Button(action: chooseDiskToWrite) {
                toolbarLabel("Write disk", icon: "square.and.arrow.up", sideKeyHeight: sideKeyHeight)
            }
            .disabled(d64Drive == nil)
            .help("Write a 35-track D64 to a compatible drive at address 8–11")
            toolbarLabel("Tools", icon: "slider.horizontal.3", sideKeyHeight: sideKeyHeight)
                .accessibilityHidden(true)
                .overlay {
                    ToolsMenuButton(entries: [
                        .item("Create Empty .D64…") { saveFilesAsD64([]) },
                        .item("Load .D64 Image…") { loadD64Image() },
                        .item("Use selected files…", enabled: canUseLooseFiles) { offerFiles(selectedLocalFiles) },
                        .item("Review file types…", enabled: canUseLooseFiles) { openComposer(selectedLocalFiles) },
                        .separator,
                        .item("Clean drive head…", enabled: cleaningDrive != nil) { showsCleaning = true },
                        .item("Format disk…", enabled: d64Drive != nil) { showsFormat = true },
                        .separator,
                        .item("Identify drive", enabled: !drives.isEmpty) { execute(["identify", String(selected)]) },
                        .item("Drive status", enabled: !drives.isEmpty) { execute(["status", String(selected)]) },
                        .item("Reset IEC bus…") { confirmsReset = true }
                    ])
                }
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.vertical, sideKeyHeight == nil ? 6 : 0)
        .overlay(alignment: .top) { if sideKeyHeight == nil { Divider() } }
    }

    private var canUseLooseFiles: Bool {
        !selectedLocalFiles.isEmpty && !selectedLocalFiles.contains(where: isD64)
    }

    private func toolbarLabel(_ title: String, icon: String, sideKeyHeight: CGFloat?) -> some View {
        Group {
            if classic, let artwork = bundledArtwork(title.lowercased().replacingOccurrences(of: " ", with: "-"), extension: "webp") {
                Image(nsImage: artwork).resizable().interpolation(.high).scaledToFit()
                    .frame(height: sideKeyHeight ?? classicKeyHeight)
                    .frame(height: sideKeyHeight.map { $0 * sideKeyCrop } ?? classicKeyHeight)
                    .clipped()
            } else {
                VStack(spacing: 5) {
                    Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(title).font(.callout.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 68)
                .background(
                    LinearGradient(colors: [
                        Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12),
                        Color(nsColor: .controlBackgroundColor)
                    ], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.28)) }
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityLabel(title)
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

    private func transferDisk(drive: Int, adapter: String, imageToWrite: Data? = nil, destination: URL? = nil,
                              formatFirst: Bool = false, verify: Bool = false) {
        let writing = imageToWrite != nil
        let warning = writing ? "The floppy may have been partially overwritten." : nil
        let title = formatFirst ? "Formatting disk…" : (writing ? "Writing disk…" : "Reading disk…")
        startOperation(title, failureNote: warning, blockMap: formatFirst ? .format : (writing ? .write : .read)) {
            if writing { clearDiskListing("Read the directory again after writing.") }
            if formatFirst {
                let format = try await runFormat(drive: drive, adapter: adapter, name: "NEW DISK", id: "00")
                guard Bridge.driveCommandSucceeded(format), Bridge.formatProgress(format.output) == 1 else {
                    failed = true
                    log = "Formatting did not complete. The image was not written.\n" + format.output
                    return
                }
                operationTitle = "Writing disk…"
                blockMapMode = .write
                processedBlocks = 0
                operationProgress = 0
            }
            let (result, data) = try await Bridge.transfer(
                adapter: adapter, drive: drive, imageToWrite: imageToWrite
            ) { output in
                if let sectors = Bridge.processedDiskSectors(output) {
                    processedBlocks = max(processedBlocks, D64.processedDataBlocks(afterSectors: sectors))
                    updateProgress(Double(sectors) / Double(D64.blockCount))
                } else if let progress = Bridge.diskProgress(output) {
                    updateProgress(progress)
                }
            }
            guard Bridge.fullDiskCopied(result) else {
                failed = true
                log = "Disk transfer did not copy all 683 blocks.\n" + result.output
                if let warning { log += "\n" + warning }
                return
            }
            processedBlocks = D64.dataBlocks
            updateProgress(1)
            if let destination, let data {
                try data.write(to: destination, options: .atomic)
                log = "Read 683 blocks into \(destination.lastPathComponent)."
                if destination.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                    openFolder(folder)
                }
            } else if writing {
                log = "Wrote 683 blocks to drive \(drive)."
                if verify, let imageToWrite {
                    operationTitle = "Verifying disk…"
                    blockMapMode = .read
                    processedBlocks = 0
                    operationProgress = 0
                    do {
                        let (verification, readback) = try await Bridge.transfer(adapter: adapter, drive: drive) { output in
                            if let sectors = Bridge.processedDiskSectors(output) {
                                processedBlocks = max(processedBlocks, D64.processedDataBlocks(afterSectors: sectors))
                                updateProgress(Double(sectors) / Double(D64.blockCount))
                            }
                        }
                        guard Bridge.fullDiskCopied(verification), readback == imageToWrite else {
                            failed = true
                            log = "Disk written, but verification failed. The readback did not match the image.\n" + verification.output
                            return
                        }
                        log = "Wrote and verified all 683 blocks on drive \(drive)."
                    } catch is CancellationError {
                        log = "Disk written. Verification cancelled."
                        return
                    } catch {
                        failed = true
                        log = "Disk written, but verification failed: \(error.localizedDescription)"
                        return
                    }
                }
                await refreshDiskDirectory(adapter: adapter, drive: drive)
            }
        }
    }

    private var activeDiskListing: CommodoreDirectory? {
        mountedImage?.image.listing ?? diskListing
    }

    private var commodoreSourceBar: some View {
        HStack {
            Text(mountedImage?.url.lastPathComponent ?? "Drag Mac files here")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if mountedImage != nil {
                Button(action: closeD64Image) {
                    Image(systemName: "eject")
                }
                .help("Close image and return to the physical drive")
                .accessibilityLabel("Close D64 image")
            }
            Button("Load .D64 Image…", action: loadD64Image)
        }
        .disabled(busy)
        .controlSize(.small)
        .padding(.trailing, 17)
        .frame(height: panelSubtitleHeight)
    }

    private func loadD64Image() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [d64Type]
        panel.directoryURL = mountedImage?.url.deletingLastPathComponent() ?? folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let image = try D64.Image(url: url)
            mountedImage = MountedImage(url: url, image: image)
            selectedDiskFiles.removeAll()
            failed = false
            log = "Loaded \(url.lastPathComponent)."
        } catch {
            failed = true
            log = "Could not load \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func closeD64Image() {
        mountedImage = nil
        selectedDiskFiles.removeAll()
    }

    private var commodoreFiles: some View {
        VStack(alignment: .leading, spacing: panelSpacing) {
            Label("Commodore directory", systemImage: "externaldrive").frame(height: panelHeaderHeight)
            commodoreSourceBar
            Group {
                if showDiskMosaic, let blockMapMode {
                    DiskBlockMap(mode: blockMapMode, processed: processedBlocks)
                        .padding(7)
                } else if let listing = activeDiskListing, mountedImage != nil || !listing.entries.isEmpty {
                    commodoreDirectoryList(listing)
                } else {
                    ScrollView {
                        Text(directory).font(.system(.body, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .foregroundStyle(commodoreText)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .background(commodoreScreen)
            .cornerRadius(6)
            .overlay {
                if dropTargeted && !busy && mountedImage == nil {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.json.identifier], isTargeted: $dropTargeted, perform: acceptDrop)
            VStack(spacing: 9) {
                HStack {
                    Text("\(selectedDiskFiles.count) selected")
                    Spacer()
                    Button("Select all files") { selectedDiskFiles = copyableDiskIDs }
                        .disabled(copyableDiskIDs.isEmpty || allDiskFilesSelected || busy)
                    Button("Clear All") { selectedDiskFiles.removeAll() }
                        .disabled(selectedDiskFiles.isEmpty || busy)
                }
                HStack {
                    Text(mountedImage != nil ? "D64 image · Read only" : driveBlocks.map { "Floppy free: \($0 * D64.payloadBytes) bytes" }
                         ?? (d64Drive == nil ? "No compatible drive selected" : "Read Directory for free space"))
                        .foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("Copy to Mac…") { offerDiskFiles(selectedDiskFiles) }
                        .disabled(selectedDiskFiles.isEmpty || busy)
                }
            }
            .font(.caption)
            .controlSize(.small)
            .padding(.trailing, 17)
            .frame(height: panelFooterHeight, alignment: .top)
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

    private var copyableDiskIDs: Set<UUID> {
        if let image = mountedImage?.image {
            return Set(image.listing.entries.filter(image.canCopy).map(\.id))
        }
        guard d64Drive != nil, let diskListing else { return [] }
        return Set(diskListing.entries.filter { diskListing.canCopy($0) }.map(\.id))
    }

    private var allDiskFilesSelected: Bool {
        !copyableDiskIDs.isEmpty && selectedDiskFiles == copyableDiskIDs
    }

    private func commodoreDirectoryList(_ listing: CommodoreDirectory) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if let heading = listing.heading {
                    Text(heading).fontWeight(.semibold).padding(.bottom, 4)
                }
                ForEach(listing.entries) { entry in
                    let checked = selectedDiskFiles.contains(entry.id)
                    let enabled = copyableDiskIDs.contains(entry.id)
                    HStack(spacing: 8) {
                        Button {
                            if checked { selectedDiskFiles.remove(entry.id) }
                            else { selectedDiskFiles.insert(entry.id) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .frame(width: 16)
                                Image(systemName: "doc").frame(width: 17)
                                Text(entry.name).lineLimit(1)
                                Spacer()
                                Text(entry.kind)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled || busy)
                        .accessibilityAddTraits(checked ? .isSelected : [])
                        if enabled && !busy {
                            Image(systemName: "line.3.horizontal")
                                .padding(.horizontal, 4).contentShape(Rectangle())
                                .help("Drag this file or the selected files to Mac files")
                                .onDrag {
                                    let ids = checked ? selectedDiskFiles : [entry.id]
                                    let data = (try? JSONEncoder().encode(ids)) ?? Data()
                                    return NSItemProvider(item: data as NSData, typeIdentifier: Self.diskSelectionType)
                                }
                        } else {
                            Color.clear.frame(width: 20, height: 1)
                        }
                    }
                    .padding(.vertical, 3)
                    .background(checked ? Color.white.opacity(0.14) : .clear)
                }
            }
            .padding(12)
        }
        .font(.system(.body, design: .monospaced))
        .foregroundStyle(commodoreText)
    }

    private func acceptDiskDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !busy, let provider = providers.first else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: Self.diskSelectionType) { data, _ in
            guard let data, let ids = try? JSONDecoder().decode(Set<UUID>.self, from: data) else { return }
            Task { @MainActor in offerDiskFiles(ids) }
        }
        return true
    }

    private func offerDiskFiles(_ ids: Set<UUID>) {
        guard !busy, !ids.isEmpty, ids.isSubset(of: copyableDiskIDs) else { return }
        selectedDiskFiles = ids
        if mountedImage == nil, allDiskFilesSelected, ids.count == diskListing?.entries.count {
            wantsDiskExport = true
        } else {
            copyDiskFilesToMac()
        }
    }

    private func copyDiskFilesToMac() {
        let image = mountedImage?.image
        let drive = d64Drive
        guard let listing = activeDiskListing, image != nil || drive != nil else { return }
        let ids = selectedDiskFiles.intersection(copyableDiskIDs)
        let files = listing.entries.filter { ids.contains($0.id) }
        guard !files.isEmpty else { return }
        let destination = folder
        let currentAdapter = adapter
        startOperation("Copying to Mac…", initialProgress: 0,
                       failureNote: "Files already copied remain in the Mac folder.") {
            if image == nil, let drive {
                let current = try await Bridge.readDirectory(adapter: currentAdapter, drive: drive.id)
                let currentListing = CommodoreDirectory(raw: current.rawOutput)
                guard Bridge.driveCommandSucceeded(current), currentListing.text == listing.text else {
                    clearDiskListing("Read Directory again before copying files.")
                    failed = true
                    log = "The floppy directory changed or could not be read."
                    return
                }
            }
            let manager = FileManager.default
            let staging = destination.appendingPathComponent(".opencbm-\(UUID().uuidString)", isDirectory: true)
            try manager.createDirectory(at: staging, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            defer {
                try? manager.removeItem(at: staging)
                if folder == destination { openFolder(destination) }
            }
            let payload = staging.appendingPathComponent("file")
            for (index, entry) in files.enumerated() {
                try Task.checkCancellation()
                operationTitle = "Copying to Mac \(index + 1) of \(files.count)…"
                if let image {
                    await Task.yield()
                    try Task.checkCancellation()
                    try image.contents(of: entry).write(to: payload)
                } else if let drive, let name = entry.readArgument {
                    let result = try await Bridge.readFile(named: name, adapter: currentAdapter,
                                                           drive: drive.id, output: payload)
                    guard Bridge.driveCommandSucceeded(result),
                          !result.output.contains("[Warning]"), !result.output.contains("[Fatal]"),
                          manager.fileExists(atPath: payload.path) else {
                        failed = true
                        log = "Copied \(index) of \(files.count) files. \(entry.name) failed.\n" + result.output
                        return
                    }
                }

                let preferred = destination.appendingPathComponent(entry.macName)
                var target = preferred
                var suffix = 2
                while manager.fileExists(atPath: target.path) {
                    let stem = preferred.deletingPathExtension().lastPathComponent
                    target = destination.appendingPathComponent("\(stem)-\(suffix).\(preferred.pathExtension)")
                    suffix += 1
                }
                try manager.moveItem(at: payload, to: target)
                updateProgress(Double(index + 1) / Double(files.count))
                log = "Copied \(index + 1) of \(files.count) files to \(destination.path)."
            }
        }
    }

    private func offerFiles(_ urls: [URL]) {
        guard !urls.isEmpty, urls.allSatisfy(looseFiles.contains) else { return }
        pendingFiles = urls
    }

    private func saveFilesAsD64(_ urls: [URL]) {
        let panel = diskSavePanel(name: "disk.d64", folder: folder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = url.deletingPathExtension().lastPathComponent
            let image = try urls.isEmpty ? D64.createEmpty(name: name)
                : D64.create(name: name, files: urls.map { D64File(url: $0) })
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
        let loose = urls.filter(looseFiles.contains)
        guard urls.isEmpty || !loose.isEmpty else {
            log = "Select loose files to create a D64. Use Write disk to write an existing image."
            return
        }
        composer = loose.map { D64File(url: $0) }
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !busy, mountedImage == nil, let provider = providers.first else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.json.identifier) { data, _ in
            guard let data, let urls = try? JSONDecoder().decode([URL].self, from: data) else { return }
            Task { @MainActor in
                guard !busy, mountedImage == nil, composer == nil, !showsFormat, !showsCleaning,
                      pendingWrite == nil, pendingFiles == nil else { return }
                let local = files.filter { urls.contains($0) && !isFolder($0) }
                guard !local.isEmpty else { return }
                if local.count == 1, let first = local.first, isD64(first) {
                    if d64Drive == nil {
                        log = "Detect and select a compatible drive before writing a D64."
                    } else {
                        prepareDiskWrite(first)
                    }
                } else if local.allSatisfy(looseFiles.contains) {
                    selectedFiles = Set(local)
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
            let listing = try await Bridge.readDirectory(adapter: currentAdapter, drive: drive.id)
            let entries = CommodoreDirectory(raw: listing.rawOutput)
            guard Bridge.driveCommandSucceeded(listing), let free = D64.freeBlocks(in: entries.text) else {
                failed = true
                log = "Could not read the free space on drive \(drive.id).\n" + listing.output
                return
            }
            showDiskListing(listing)
            let required = files.reduce(0) { $0 + $1.blocks }
            guard required <= free else {
                failed = true
                log = "Not enough space: \(required) blocks needed, \(free) free."
                return
            }
            clearDiskListing("Read the directory again after copying files.")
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
        startOperation("Formatting disk…", failureNote: "The floppy may have been partially formatted.", blockMap: .format) {
            clearDiskListing("Read the directory again after formatting.")
            let result = try await runFormat(drive: drive, adapter: currentAdapter, name: name, id: id)
            if Bridge.driveCommandSucceeded(result), Bridge.formatProgress(result.output) == 1 {
                processedBlocks = D64.dataBlocks
                updateProgress(1)
                log = "Formatted 35 tracks on drive \(drive)."
                await refreshDiskDirectory(adapter: currentAdapter, drive: drive)
            } else {
                failed = true
                log = "Formatting did not complete.\n" + result.output
            }
        }
    }

    private func runFormat(drive: Int, adapter: String, name: String, id: String) async throws -> CommandResult {
        try await Bridge.run(
                adapter: adapter, arguments: ["--progress", "--verify", "--status", String(drive), "\(name),\(id)"],
                tool: "cbmformat", timeout: 180
        ) { output in
            if let tracks = Bridge.formattedTracks(output) {
                processedBlocks = max(processedBlocks, D64.processedDataBlocks(afterTracks: tracks))
                updateProgress(Double(tracks) / 35)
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

    private func clearDiskListing(_ message: String) {
        directory = message
        diskListing = nil
        if mountedImage == nil { selectedDiskFiles.removeAll() }
    }

    private func showDiskListing(_ result: CommandResult) {
        let listing = CommodoreDirectory(raw: result.rawOutput)
        directory = listing.text
        diskListing = listing
        if mountedImage == nil { selectedDiskFiles.removeAll() }
    }

    private func loadDirectory() {
        closeD64Image()
        let drive = selected
        let currentAdapter = adapter
        startOperation("Reading directory…") {
            clearDiskListing("Reading directory…")
            let result = try await Bridge.readDirectory(adapter: currentAdapter, drive: drive)
            guard Bridge.driveCommandSucceeded(result) else {
                failed = true
                clearDiskListing(result.output.isEmpty ? "Could not read the directory." : result.output)
                log = directory
                return
            }
            showDiskListing(result)
            log = directory
        }
    }

    private func refreshDiskDirectory(adapter: String, drive: Int) async {
        if let result = try? await Bridge.readDirectory(adapter: adapter, drive: drive),
           Bridge.driveCommandSucceeded(result) {
            showDiskListing(result)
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
        VStack(alignment: .leading, spacing: panelSpacing) {
            Label("Mac files", systemImage: "folder")
                .frame(height: panelHeaderHeight)
            HStack {
                Text(folderError ?? folder.path).lineLimit(1).truncationMode(.middle)
                    .font(.caption)
                Spacer(minLength: 4)
                Button { if let parentFolder { openFolder(parentFolder) } } label: {
                    Label("Up", systemImage: "arrow.up")
                }
                .disabled(parentFolder == nil)
                .help("Open the parent folder")
                Button("Choose folder…", action: chooseMacFolder)
            }
            .controlSize(.small)
            .padding(.trailing, 17)
            .frame(height: panelSubtitleHeight)
            List(files, id: \.self) { url in
                if isFolder(url) {
                    Button { openFolder(url) } label: {
                        HStack(spacing: 8) {
                            Color.clear.frame(width: 16, height: 1).accessibilityHidden(true)
                            macFileLabel(url, icon: "folder")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    let selectable = looseFiles.contains(url)
                    HStack(spacing: 8) {
                        if selectable {
                            Button {
                                if selectedFiles.contains(url) { selectedFiles.remove(url) }
                                else { selectedFiles.insert(url) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: selectedFiles.contains(url) ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(selectedFiles.contains(url) ? Color.accentColor : Color.secondary)
                                        .frame(width: 16)
                                    macFileLabel(url, icon: "doc")
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedFiles.contains(url) ? .isSelected : [])
                        } else {
                            Color.clear.frame(width: 16, height: 1).accessibilityHidden(true)
                            macFileLabel(url, icon: ["d64", "d71", "d81", "t64"].contains(url.pathExtension.lowercased())
                                         ? "opticaldisc" : "doc")
                            Spacer(minLength: 0)
                        }
                        if selectable || isD64(url) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                                .padding(.horizontal, 4).contentShape(Rectangle())
                                .help("Drag this file or the selected files")
                                .onDrag {
                                    let urls = selectedFiles.contains(url) ? selectedLocalFiles : [url]
                                    let data = (try? JSONEncoder().encode(urls)) ?? Data()
                                    return NSItemProvider(item: data as NSData, typeIdentifier: UTType.json.identifier)
                                }
                        }
                    }
                    .listRowBackground(selectedFiles.contains(url) ? Color.accentColor.opacity(0.13) : Color.clear)
                }
            }
            .frame(maxHeight: .infinity)
            VStack(spacing: 9) {
                HStack {
                    Text("\(selectedLocalFiles.count) selected")
                    Spacer()
                    Button("Select all files") { selectedFiles = looseFiles }
                        .disabled(looseFiles.isEmpty || selectedFiles == looseFiles)
                    Button("Clear All") { selectedFiles.removeAll() }
                        .disabled(selectedFiles.isEmpty)
                }
                HStack {
                    if selectedBlocks > 0 {
                        Text(capacitySummary)
                            .font(.callout.bold())
                            .foregroundStyle(selectedBlocks > (driveBlocks ?? D64.dataBlocks) ? Color.red : Color.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Use selected files…") { offerFiles(selectedLocalFiles) }
                        .disabled(!canUseLooseFiles || selectedBlocks > D64.dataBlocks || selectedLocalFiles.count > 144)
                }
            }
            .font(.caption)
            .controlSize(.small)
            .padding(.trailing, 17)
            .frame(height: panelFooterHeight, alignment: .top)
        }
    }

    private func macFileLabel(_ url: URL, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).frame(width: 17)
                .accessibilityHidden(true)
            Text(url.lastPathComponent).lineLimit(1)
        }
    }

    private func chooseMacFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        if panel.runModal() == .OK, let chosen = panel.url { openFolder(chosen) }
    }

    private var capacitySummary: String {
        let available = driveBlocks ?? D64.dataBlocks
        let remaining = available - selectedBlocks
        let target = driveBlocks == nil ? "D64" : "Floppy"
        let bytes = abs(remaining) * D64.payloadBytes
        let used = selectedBlocks * D64.payloadBytes
        return remaining < 0 ? "\(used) B · \(target): \(bytes) B over" : "\(used) B · \(target): \(bytes) B left"
    }

    private func isFolder(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            && directory.boolValue
    }

    private func openFolder(_ url: URL) {
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]
            )
            files = entries.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            fileSizes = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
                guard let values = try? entry.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true, let size = values.fileSize else { return nil }
                return (entry, size)
            })
            if folder != url { selectedFiles.removeAll() }
            else { selectedFiles.formIntersection(looseFiles) }
            folder = url
            folderError = nil
        } catch {
            folderError = error.localizedDescription
        }
    }

    private func execute(_ args: [String], detection: Bool = false, reset: Bool = false) {
        let currentAdapter = adapter
        let title = detection ? "Detecting drives…" : (reset ? "Resetting bus…" : "Querying drive…")
        startOperation(title) {
            if detection {
                drives = []
                clearDiskListing("No directory loaded.")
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
            if reset {
                drives = []
                clearDiskListing("Detect devices after reset.")
                if log.isEmpty { log = "IEC bus reset." }
            }
        }
    }

    private func startOperation(_ title: String, initialProgress: Double? = nil, failureNote: String? = nil,
                                cancellable: Bool = true, blockMap: DiskBlockMap.Mode? = nil, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        operationTitle = title
        operationProgress = initialProgress
        canCancel = cancellable
        blockMapMode = blockMap
        processedBlocks = 0
        failed = false
        operation = Task { @MainActor in
            defer {
                operationTitle = nil
                operationProgress = nil
                blockMapMode = nil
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
private func bundledArtwork(_ name: String, extension fileExtension: String) -> NSImage? {
    guard let url = Bundle.main.url(forResource: name, withExtension: fileExtension) else { return nil }
    return NSImage(contentsOf: url)
}

struct DriveArt: View {
    let model: String?
    let active: Bool
    let failed: Bool

    private var artwork: (name: String, ext: String, power: CGPoint, activity: CGPoint, led: CGSize) {
        let label = model?.uppercased() ?? ""
        if label.contains("1571") {
            return ("1571-opencbm", "webp", CGPoint(x: 164, y: 318), CGPoint(x: 278, y: 318),
                    CGSize(width: 80, height: 14))
        }
        if label.contains("1541C") || label.contains("1541-C") || label.contains("1541 C") {
            return ("1541c-opencbm", "webp", CGPoint(x: 154, y: 520), CGPoint(x: 364, y: 520),
                    CGSize(width: 39, height: 39))
        }
        if label.contains("1541-II") {
            return ("1541-II", "webp", CGPoint(x: 144, y: 436), CGPoint(x: 144, y: 467),
                    CGSize(width: 42, height: 13))
        }
        return ("1541", "png", CGPoint(x: 153, y: 519), CGPoint(x: 365, y: 519),
                CGSize(width: 31, height: 31))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: !active && !failed)) { context in
            GeometryReader { geometry in
                let scale = min(geometry.size.width / 1344, geometry.size.height / 756)
                let w = 1344 * scale
                let h = 756 * scale
                let lit = (active || failed) && Int(context.date.timeIntervalSinceReferenceDate * (failed ? 4 : 7)) % 2 == 0
                ZStack {
                    if let image = bundledArtwork(artwork.name, extension: artwork.ext) {
                        Image(nsImage: image).resizable().frame(width: w, height: h)
                    }
                    indicator(color: .green, on: model != nil, scale: scale)
                        .position(x: artwork.power.x * scale, y: artwork.power.y * scale)
                    indicator(color: .red, on: lit, scale: scale)
                        .position(x: artwork.activity.x * scale, y: artwork.activity.y * scale)
                }
                .frame(width: w, height: h)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
        .accessibilityLabel("\(model ?? "1541") illustration")
    }

    private func indicator(color: Color, on: Bool, scale: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: artwork.led.height * 0.45 * scale)
            .fill(on ? color.opacity(0.12) : .black.opacity(0.73))
            .frame(width: artwork.led.width * scale, height: artwork.led.height * scale)
    }
}
