import AppKit
import Combine
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import PDFKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

@MainActor
final class ClickyShelfStore: ObservableObject {
    static let shared = ClickyShelfStore()

    @Published private(set) var items: [ClickyShelfItem] = [] {
        didSet { save() }
    }
    @Published var selectedIDs: Set<ClickyShelfItem.ID> = []
    @Published var isLoadingDrop = false

    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    var selectedItems: [ClickyShelfItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    private init() {
        fileURL = ClickyStorage.shelfDirectory.appendingPathComponent("items.json")
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        items = load()
    }

    func add(_ newItems: [ClickyShelfItem]) {
        guard !newItems.isEmpty else { return }
        var merged = items
        var seen = Set(merged.map(\.identityKey))
        for item in newItems where !seen.contains(item.identityKey) {
            merged.insert(item, at: 0)
            seen.insert(item.identityKey)
        }
        items = merged
    }

    func addFileURLs(_ urls: [URL]) {
        let newItems = urls.compactMap { url -> ClickyShelfItem? in
            guard let bookmark = try? ClickyBookmark(url: url).data else { return nil }
            return ClickyShelfItem(kind: .file(bookmark: bookmark))
        }
        add(newItems)
    }

    func addText(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        add([ClickyShelfItem(kind: .text(clean))])
    }

    func addLink(_ url: URL) {
        add([ClickyShelfItem(kind: .link(url))])
    }

    func rename(_ item: ClickyShelfItem, title: String) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        items[index].updatedAt = Date()
    }

    func remove(_ item: ClickyShelfItem) {
        if item.isTemporary, case .file(let data) = item.kind, let url = ClickyBookmark(data: data).resolveURL() {
            try? FileManager.default.removeItem(at: url)
        }
        items.removeAll { $0.id == item.id }
        selectedIDs.remove(item.id)
    }

    func clearAll() {
        for item in items {
            if item.isTemporary, case .file(let data) = item.kind, let url = ClickyBookmark(data: data).resolveURL() {
                try? FileManager.default.removeItem(at: url)
            }
        }
        items.removeAll()
        selectedIDs.removeAll()
    }

    func toggleSelection(_ item: ClickyShelfItem) {
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }

    func resolvedURL(for item: ClickyShelfItem) -> URL? {
        guard case .file(let bookmark) = item.kind else { return nil }
        let resolved = ClickyBookmark(data: bookmark).resolve()
        if let refreshed = resolved.refreshedData,
           let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].kind = .file(bookmark: refreshed)
        }
        return resolved.url
    }

    func context(for item: ClickyShelfItem) -> ClickyPendingContext {
        switch item.kind {
        case .text(let text):
            return ClickyPendingContext(title: item.displayTitle, body: text, source: "Shelf Text")
        case .link(let url):
            return ClickyPendingContext(title: item.displayTitle, body: url.absoluteString, source: "Shelf Link")
        case .file:
            guard let url = resolvedURL(for: item) else {
                return ClickyPendingContext(title: item.displayTitle, body: "File could not be resolved.", source: "Shelf File")
            }
            let body: String
            if let text = try? String(contentsOf: url, encoding: .utf8), text.count <= 40_000 {
                body = "File: \(url.path)\n\n\(text)"
            } else {
                body = "File: \(url.path)"
            }
            return ClickyPendingContext(title: item.displayTitle, body: body, source: "Shelf File")
        }
    }

    func loadDropProviders(_ providers: [NSItemProvider]) {
        guard !providers.isEmpty else { return }
        isLoadingDrop = true
        Task {
            let dropped = await ClickyShelfDropService.items(from: providers)
            await MainActor.run {
                add(dropped)
                isLoadingDrop = false
            }
        }
    }

    private func load() -> [ClickyShelfItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([ClickyShelfItem].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.createdAt > $1.createdAt }
    }

    private func save() {
        do {
            let data = try encoder.encode(items)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Clicky shelf save failed: \(error.localizedDescription)")
        }
    }
}

enum ClickyShelfDropService {
    static func items(from providers: [NSItemProvider]) async -> [ClickyShelfItem] {
        var results: [ClickyShelfItem] = []
        for provider in providers {
            if let item = await process(provider) {
                results.append(item)
            }
        }
        return results
    }

    private static func process(_ provider: NSItemProvider) async -> ClickyShelfItem? {
        if let url = await provider.clickyExtractFileURL(),
           let item = makeFileItem(url: url, isTemporary: false) {
            return item
        }

        if let url = await provider.clickyExtractURL() {
            if url.isFileURL {
                return makeFileItem(url: url, isTemporary: false)
            }
            return ClickyShelfItem(kind: .link(url))
        }

        if let text = await provider.clickyExtractText() {
            return ClickyShelfItem(kind: .text(text))
        }

        if let data = await provider.clickyLoadData(),
           let url = try? ClickyTemporaryFileService.shared.createStoredDataFile(data: data, suggestedName: provider.suggestedName),
           let item = makeFileItem(url: url, isTemporary: true) {
            return item
        }

        return nil
    }

    private static func makeFileItem(url: URL, isTemporary: Bool) -> ClickyShelfItem? {
        guard let bookmark = try? ClickyBookmark(url: url).data else { return nil }
        return ClickyShelfItem(kind: .file(bookmark: bookmark), isTemporary: isTemporary)
    }
}

enum ClickyShelfActionService {
    @MainActor
    static func open(_ item: ClickyShelfItem) {
        switch item.kind {
        case .file:
            withFileURL(item) { NSWorkspace.shared.open($0) }
        case .link(let url):
            NSWorkspace.shared.open(url)
        case .text(let text):
            copy(text)
        }
    }

    @MainActor
    static func reveal(_ item: ClickyShelfItem) {
        withFileURL(item) { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    }

    @MainActor
    static func quickLook(_ item: ClickyShelfItem) {
        guard let url = ClickyShelfStore.shared.resolvedURL(for: item) else { return }
        ClickyQuickLookService.shared.show(urls: [url])
    }

    @MainActor
    static func share(_ items: [ClickyShelfItem], from view: NSView?) {
        let shareItems = items.flatMap { item -> [Any] in
            switch item.kind {
            case .file:
                return ClickyShelfStore.shared.resolvedURL(for: item).map { [$0] } ?? []
            case .link(let url):
                return [url]
            case .text(let text):
                return [text as NSString]
            }
        }
        guard !shareItems.isEmpty else { return }
        let picker = NSSharingServicePicker(items: shareItems)
        if let view {
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        } else {
            picker.show(relativeTo: .zero, of: NSApp.keyWindow?.contentView ?? NSView(), preferredEdge: .minY)
        }
    }

    @MainActor
    static func copy(_ item: ClickyShelfItem) {
        switch item.kind {
        case .file:
            if let url = ClickyShelfStore.shared.resolvedURL(for: item) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
        case .link(let url):
            copy(url.absoluteString)
        case .text(let text):
            copy(text)
        }
    }

    @MainActor
    static func copyPath(_ item: ClickyShelfItem) {
        guard let url = ClickyShelfStore.shared.resolvedURL(for: item) else { return }
        copy(url.path)
    }

    @MainActor
    static func convertImage(_ item: ClickyShelfItem, format: ClickyImageFormat) async {
        guard let url = ClickyShelfStore.shared.resolvedURL(for: item),
              let output = try? await ClickyImageService.shared.convertImage(at: url, format: format) else {
            return
        }
        ClickyShelfStore.shared.addFileURLs([output])
    }

    @MainActor
    static func removeBackground(_ item: ClickyShelfItem) async {
        guard let url = ClickyShelfStore.shared.resolvedURL(for: item),
              let output = try? await ClickyImageService.shared.removeBackground(from: url) else {
            return
        }
        ClickyShelfStore.shared.addFileURLs([output])
    }

    @MainActor
    static func createPDF(from items: [ClickyShelfItem]) async {
        let urls = items.compactMap { ClickyShelfStore.shared.resolvedURL(for: $0) }
        guard let output = try? await ClickyImageService.shared.createPDF(from: urls) else { return }
        ClickyShelfStore.shared.addFileURLs([output])
    }

    @MainActor
    static func compress(_ items: [ClickyShelfItem]) async {
        let urls = items.compactMap { ClickyShelfStore.shared.resolvedURL(for: $0) }
        guard let output = try? await ClickyCompressionService.shared.zip(urls: urls) else { return }
        ClickyShelfStore.shared.addFileURLs([output])
    }

    @MainActor
    private static func withFileURL(_ item: ClickyShelfItem, action: (URL) -> Void) {
        guard let url = ClickyShelfStore.shared.resolvedURL(for: item) else { return }
        url.clickyAccessSecurityScopedResource { action($0) }
    }

    @MainActor
    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

@MainActor
final class ClickyQuickLookService: ObservableObject {
    static let shared = ClickyQuickLookService()

    @Published var urls: [URL] = []
    @Published var selectedURL: URL?
    private var accessingURLs: [URL] = []

    func show(urls: [URL]) {
        stopAccessing()
        accessingURLs = urls.filter { url in
            url.isFileURL ? url.startAccessingSecurityScopedResource() : true
        }
        self.urls = accessingURLs
        selectedURL = accessingURLs.first
    }

    func stopAccessing() {
        for url in accessingURLs where url.isFileURL {
            url.stopAccessingSecurityScopedResource()
        }
        accessingURLs.removeAll()
        urls.removeAll()
        selectedURL = nil
    }
}

enum ClickyImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg
    case tiff

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        }
    }

    var bitmapFileType: NSBitmapImageRep.FileType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        }
    }
}

@MainActor
final class ClickyImageService {
    static let shared = ClickyImageService()
    private init() {}

    func convertImage(at url: URL, format: ClickyImageFormat) async throws -> URL {
        guard let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: format.bitmapFileType, properties: [:]) else {
            throw NSError(domain: "ClickyImageService", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not convert image"])
        }
        let name = "\(url.deletingPathExtension().lastPathComponent).\(format.fileExtension)"
        return try ClickyTemporaryFileService.shared.createStoredDataFile(data: data, suggestedName: name)
    }

    func removeBackground(from url: URL) async throws -> URL {
        guard let inputImage = NSImage(contentsOf: url),
              let cgImage = inputImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "ClickyImageService", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid image"])
        }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage)
        try handler.perform([request])
        guard let result = request.results?.first else {
            throw NSError(domain: "ClickyImageService", code: 3, userInfo: [NSLocalizedDescriptionKey: "Background removal failed"])
        }
        let mask = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        let output = try apply(mask: mask, to: cgImage)
        let processed = NSImage(cgImage: output, size: inputImage.size)
        guard let tiff = processed.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ClickyImageService", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not save processed image"])
        }
        let name = "\(url.deletingPathExtension().lastPathComponent)-no-background.png"
        return try ClickyTemporaryFileService.shared.createStoredDataFile(data: data, suggestedName: name)
    }

    func createPDF(from urls: [URL]) async throws -> URL {
        let document = PDFDocument()
        for url in urls where isImageFile(url) {
            if let image = NSImage(contentsOf: url), let page = PDFPage(image: image) {
                document.insert(page, at: document.pageCount)
            }
        }
        guard document.pageCount > 0, let data = document.dataRepresentation() else {
            throw NSError(domain: "ClickyImageService", code: 5, userInfo: [NSLocalizedDescriptionKey: "No image pages"])
        }
        return try ClickyTemporaryFileService.shared.createStoredDataFile(data: data, suggestedName: "clicky-images.pdf")
    }

    func isImageFile(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return type.conforms(to: .image)
    }

    private func apply(mask: CVPixelBuffer, to image: CGImage) throws -> CGImage {
        let filter = CIFilter.blendWithMask()
        filter.inputImage = CIImage(cgImage: image)
        filter.maskImage = CIImage(cvPixelBuffer: mask)
        filter.backgroundImage = CIImage.empty()
        guard let output = filter.outputImage,
              let result = CIContext().createCGImage(output, from: output.extent) else {
            throw NSError(domain: "ClickyImageService", code: 6, userInfo: [NSLocalizedDescriptionKey: "Mask application failed"])
        }
        return result
    }
}

@MainActor
final class ClickyCompressionService {
    static let shared = ClickyCompressionService()
    private init() {}

    func zip(urls: [URL]) async throws -> URL {
        guard !urls.isEmpty else {
            throw NSError(domain: "ClickyCompressionService", code: 1, userInfo: [NSLocalizedDescriptionKey: "No files to compress"])
        }
        let output = ClickyStorage.temporaryShelfDirectory.appendingPathComponent("clicky-shelf-\(Int(Date().timeIntervalSince1970)).zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent"] + urls.map(\.path) + [output.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "ClickyCompressionService", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Compression failed"])
        }
        return output
    }
}

final class ClickyTemporaryFileService {
    static let shared = ClickyTemporaryFileService()
    private init() {}

    func createStoredDataFile(data: Data, suggestedName: String?) throws -> URL {
        let rawName = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = rawName?.isEmpty == false ? rawName! : "dropped-data-\(UUID().uuidString).bin"
        let safeName = fileName.replacingOccurrences(of: "/", with: "-")
        let url = ClickyStorage.temporaryShelfDirectory.appendingPathComponent(safeName)
        try data.write(to: url, options: .atomic)
        return url
    }
}

extension NSItemProvider {
    func clickyExtractFileURL() async -> URL? {
        guard hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await clickyLoadURL(typeIdentifier: UTType.fileURL.identifier)
    }

    func clickyExtractURL() async -> URL? {
        guard hasItemConformingToTypeIdentifier(UTType.url.identifier) else { return nil }
        return await clickyLoadURL(typeIdentifier: UTType.url.identifier)
    }

    func clickyExtractText() async -> String? {
        for type in [UTType.utf8PlainText.identifier, UTType.plainText.identifier] where hasItemConformingToTypeIdentifier(type) {
            if let text = await clickyLoadText(typeIdentifier: type) {
                return text
            }
        }
        return nil
    }

    func clickyLoadData() async -> Data? {
        guard hasItemConformingToTypeIdentifier(UTType.data.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: UTType.data.identifier, options: nil) { item, _ in
                if let data = item as? Data {
                    continuation.resume(returning: data)
                } else if let url = item as? URL, let data = try? Data(contentsOf: url) {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func clickyLoadURL(typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let data = item as? Data,
                          let string = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: URL(string: string) ?? (string.hasPrefix("/") ? URL(fileURLWithPath: string) : nil))
                } else if let string = item as? String {
                    continuation.resume(returning: URL(string: string) ?? (string.hasPrefix("/") ? URL(fileURLWithPath: string) : nil))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func clickyLoadText(typeIdentifier: String) async -> String? {
        await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let text = item as? String {
                    continuation.resume(returning: text)
                } else if let data = item as? Data {
                    continuation.resume(returning: String(data: data, encoding: .utf8))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
