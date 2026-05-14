import AppKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let clickyToggleWorkbench = Notification.Name("clickyToggleWorkbench")
}

@MainActor
final class ClickyWorkbenchPanelManager: NSObject {
    private var panel: NSPanel?
    private var clickOutsideMonitor: Any?
    private var toggleObserver: NSObjectProtocol?

    private let companionManager: CompanionManager
    private let panelSize = NSSize(width: 720, height: 520)

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        super.init()
        toggleObserver = NotificationCenter.default.addObserver(
            forName: .clickyToggleWorkbench,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.toggle()
        }
    }

    deinit {
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
        }
        if let toggleObserver {
            NotificationCenter.default.removeObserver(toggleObserver)
        }
    }

    func toggle() {
        if panel?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    func show() {
        if panel == nil {
            createPanel()
        }
        positionNearMenuBar()
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
        installClickOutsideMonitor()
    }

    func hide() {
        panel?.orderOut(nil)
        removeClickOutsideMonitor()
    }

    private func createPanel() {
        let view = ClickyWorkbenchView(companionManager: companionManager)
            .frame(width: panelSize.width, height: panelSize.height)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: panelSize)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear

        let panel = KeyableWorkbenchPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.contentView = hosting
        self.panel = panel
    }

    private func positionNearMenuBar() {
        guard let panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let x = frame.maxX - panelSize.width - 18
        let y = frame.maxY - panelSize.height - 12
        panel.setFrame(NSRect(x: x, y: y, width: panelSize.width, height: panelSize.height), display: true)
    }

    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel else { return }
            if panel.frame.contains(NSEvent.mouseLocation) {
                return
            }
            self.hide()
        }
    }

    private func removeClickOutsideMonitor() {
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
    }
}

private final class KeyableWorkbenchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private enum ClickyWorkbenchTab: String, CaseIterable, Identifiable {
    case shelf
    case notes
    case actions

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .shelf: return "tray.full"
        case .notes: return "note.text"
        case .actions: return "bolt"
        }
    }
    var title: String {
        switch self {
        case .shelf: return "Shelf"
        case .notes: return "Notes"
        case .actions: return "Actions"
        }
    }
}

struct ClickyWorkbenchView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var quickLook = ClickyQuickLookService.shared
    @State private var tab: ClickyWorkbenchTab = .shelf

    var body: some View {
        HStack(spacing: 0) {
            rail
            Divider().background(DS.Colors.borderSubtle)
            content
        }
        .background(workbenchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(DS.Colors.borderSubtle, lineWidth: 1)
        )
        .quickLookPreview($quickLook.selectedURL, in: quickLook.urls)
        .onDisappear { quickLook.stopAccessing() }
    }

    private var rail: some View {
        VStack(spacing: 12) {
            ClickyTriangleMark(size: 22)
                .padding(.top, 16)
            ForEach(ClickyWorkbenchTab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(tab == item ? .white : DS.Colors.textSecondary)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(tab == item ? DS.Colors.accent : Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
                .help(item.title)
            }
            Spacer()
            Button {
                NotificationCenter.default.post(name: .clickyToggleWorkbench, object: nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help("Close")
            .padding(.bottom, 14)
        }
        .frame(width: 58)
        .background(DS.Colors.surface1.opacity(0.98))
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .shelf:
            ClickyShelfView(companionManager: companionManager)
        case .notes:
            ClickyNotesView(companionManager: companionManager)
        case .actions:
            ClickyLocalActionsView(companionManager: companionManager)
        }
    }

    private var workbenchBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(DS.Colors.background.opacity(0.98))
            .shadow(color: .black.opacity(0.35), radius: 22, x: 0, y: 14)
    }
}

private struct ClickyShelfView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var shelf = ClickyShelfStore.shared
    @State private var isDropTargeted = false
    @State private var renameItem: ClickyShelfItem?
    @State private var renameText = ""
    @State private var shareAnchor: NSView?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider().background(DS.Colors.borderSubtle)
            if shelf.items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(shelf.items) { item in
                            ClickyShelfRow(
                                item: item,
                                selected: shelf.selectedIDs.contains(item.id),
                                rename: {
                                    renameItem = item
                                    renameText = item.displayTitle
                                }
                            )
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(isDropTargeted ? DS.Colors.accentSubtle : Color.clear)
        .onDrop(
            of: [UTType.fileURL, UTType.url, UTType.text, UTType.data].map(\.identifier),
            isTargeted: $isDropTargeted
        ) { providers in
            shelf.loadDropProviders(providers)
            return true
        }
        .sheet(item: $renameItem) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename")
                    .font(.system(size: 14, weight: .semibold))
                TextField("Name", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { renameItem = nil }
                    Button("Save") {
                        shelf.rename(item, title: renameText)
                        renameItem = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
            .frame(width: 320)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text("Shelf")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(DS.Colors.textPrimary)
            Text("\(shelf.items.count)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
            Spacer()
            iconButton("plus", "Add files") { openFilePicker() }
            iconButton("note.text.badge.plus", "Save selected as note") { saveSelectedAsNote() }
            iconButton("captions.bubble", "Ask Clicky") { askClicky() }
            iconButton("mic", "Call voice agent") { callVoiceAgent() }
            iconButton("square.and.arrow.up", "Share") {
                ClickyShelfActionService.share(activeItems, from: shareAnchor)
            }
            .background(ShareAnchorView(anchor: $shareAnchor).frame(width: 1, height: 1))
            iconButton("archivebox", "Compress") {
                Task { await ClickyShelfActionService.compress(activeItems) }
            }
            iconButton("trash", "Clear shelf") { shelf.clearAll() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var activeItems: [ClickyShelfItem] {
        shelf.selectedItems.isEmpty ? shelf.items : shelf.selectedItems
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: shelf.isLoadingDrop ? "tray.and.arrow.down.fill" : "tray")
                .font(.system(size: 34, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
            Text("Drop files, links, text, images, or raw data")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            shelf.addFileURLs(panel.urls)
        }
    }

    private func saveSelectedAsNote() {
        let body = activeItems.map { shelf.context(for: $0).promptBlock }.joined(separator: "\n\n")
        ClickyNoteCaptureService.shared.captureExplicit(body: body, title: "Shelf selection", source: .manual)
    }

    private func askClicky() {
        companionManager.askClicky(with: activeItems.map { shelf.context(for: $0) })
    }

    private func callVoiceAgent() {
        companionManager.preloadVoiceAgentContext(activeItems.map { shelf.context(for: $0) })
    }
}

private struct ClickyShelfRow: View {
    let item: ClickyShelfItem
    let selected: Bool
    let rename: () -> Void
    @ObservedObject private var shelf = ClickyShelfStore.shared

    var body: some View {
        HStack(spacing: 10) {
            Button {
                shelf.toggleSelection(item)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : iconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(selected ? DS.Colors.accentText : DS.Colors.textSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(selected ? "Deselect" : "Select")

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            rowButton("eye", "Quick Look") { ClickyShelfActionService.quickLook(item) }
            rowButton("arrow.up.forward.app", "Open") { ClickyShelfActionService.open(item) }
            rowButton("doc.on.doc", "Copy") { ClickyShelfActionService.copy(item) }
            rowButton("pencil", "Rename", action: rename)
            rowButton("trash", "Remove") { shelf.remove(item) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? DS.Colors.accentSubtle : Color.white.opacity(0.045))
        )
    }

    private var iconName: String {
        switch item.kind {
        case .file: return "doc"
        case .text: return "text.alignleft"
        case .link: return "link"
        }
    }

    private var subtitle: String {
        switch item.kind {
        case .file:
            return ClickyShelfStore.shared.resolvedURL(for: item)?.path ?? "Security scoped file"
        case .text(let text):
            return text
        case .link(let url):
            return url.absoluteString
        }
    }

    private func rowButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textTertiary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct ClickyNotesView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var store = ClickyNotesStore.shared
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider().background(DS.Colors.borderSubtle)
            HStack(spacing: 8) {
                TextField("Capture a note", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .font(.system(size: 13))
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                iconButton("plus", "Save note") { saveDraft() }
            }
            .padding(14)
            if store.notes.isEmpty {
                Spacer()
                Text("Notes saved from Clicky, voice commands, and page captures appear here.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.notes) { note in
                            ClickyNoteRow(note: note)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text("Notes")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(DS.Colors.textPrimary)
            Text("\(store.notes.count)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
            Spacer()
            iconButton("waveform", "Save latest Clicky response") {
                ClickyNoteCaptureService.shared.captureLatestRuntime(from: companionManager)
            }
            iconButton("safari", "Capture current page") {
                Task { await ClickyCurrentPageCaptureService.shared.captureCurrentPage(addToShelf: false) }
            }
            iconButton("trash", "Clear notes") { store.clearAll() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func saveDraft() {
        guard ClickyNoteCaptureService.shared.captureExplicit(body: draft, source: .manual) != nil else { return }
        draft = ""
    }
}

private struct ClickyNoteRow: View {
    let note: ClickyNote
    @ObservedObject private var store = ClickyNotesStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: note.pinned ? "pin.fill" : "note.text")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(note.pinned ? DS.Colors.accentText : DS.Colors.textTertiary)
                Text(note.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(note.source.title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(DS.Colors.textTertiary)
            }
            Text(note.body)
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.textSecondary)
                .lineLimit(4)
            HStack(spacing: 8) {
                rowButton("doc.on.doc", "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note.body, forType: .string)
                }
                rowButton(note.pinned ? "pin.slash" : "pin", note.pinned ? "Unpin" : "Pin") {
                    store.togglePinned(note)
                }
                rowButton("trash", "Delete") { store.remove(note) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(note.pinned ? 0.08 : 0.045)))
    }

    private func rowButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textTertiary)
                .frame(width: 24, height: 22)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct ClickyLocalActionsView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var shelf = ClickyShelfStore.shared
    @ObservedObject private var notes = ClickyNotesStore.shared

    private let disabledDescriptors = [
        ("Local Project", "folder.badge.plus", "Local project descriptors are stored locally; project sync is not connected yet."),
        ("Local Flow", "point.topleft.down.curvedto.point.bottomright.up", "Flow descriptors are local only in this pass."),
        ("External Integrations", "puzzlepiece.extension", "Provider auth is intentionally unconfigured until integrations are added.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Actions")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            Divider().background(DS.Colors.borderSubtle)
            ScrollView {
                VStack(spacing: 10) {
                    actionRow("Save as Note", "note.text.badge.plus") {
                        let selected = shelf.selectedItems
                        let body = selected.map { shelf.context(for: $0).promptBlock }.joined(separator: "\n\n")
                        ClickyNoteCaptureService.shared.captureExplicit(body: body, title: "Shelf note", source: .manual)
                    }
                    actionRow("Capture Current Page", "safari") {
                        Task { await ClickyCurrentPageCaptureService.shared.captureCurrentPage(addToShelf: true) }
                    }
                    actionRow("Ask Clicky", "captions.bubble") {
                        companionManager.askClicky(with: shelf.selectedItems.map { shelf.context(for: $0) })
                    }
                    actionRow("Add to Next Clicky Prompt", "text.badge.plus") {
                        companionManager.addPendingContext(shelf.selectedItems.map { shelf.context(for: $0) })
                    }
                    actionRow("Call Voice Agent", "mic") {
                        companionManager.preloadVoiceAgentContext(shelf.selectedItems.map { shelf.context(for: $0) })
                    }
                    ForEach(disabledDescriptors, id: \.0) { descriptor in
                        disabledActionRow(descriptor.0, descriptor.1, descriptor.2)
                    }
                }
                .padding(14)
            }
        }
    }

    private func actionRow(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(DS.Colors.textTertiary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.045)))
        }
        .buttonStyle(.plain)
        .foregroundColor(DS.Colors.textPrimary)
    }

    private func disabledActionRow(_ title: String, _ symbol: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.textTertiary)
                    .lineLimit(2)
            }
            Spacer()
            Image(systemName: "lock")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(DS.Colors.textTertiary)
        }
        .padding(10)
        .foregroundColor(DS.Colors.textSecondary)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }
}

private struct ClickyTriangleMark: View {
    let size: CGFloat

    var body: some View {
        ClickyWorkbenchTriangle()
            .fill(DS.Colors.overlayCursorBlue)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(35))
            .shadow(color: DS.Colors.overlayCursorBlue.opacity(0.55), radius: 6)
    }
}

private struct ClickyWorkbenchTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct ShareAnchorView: NSViewRepresentable {
    @Binding var anchor: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { anchor = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { anchor = nsView }
    }
}
