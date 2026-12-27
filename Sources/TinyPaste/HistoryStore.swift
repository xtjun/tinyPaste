import Foundation
import CryptoKit

enum HistoryItemKind: String, Codable {
    case text
    case image
    case file
}

struct ImageMeta: Codable, Equatable {
    var fileName: String
    var thumbName: String?
    var pixelWidth: Int
    var pixelHeight: Int
    var byteSize: Int
    var sha256: String
}

struct FileMeta: Codable, Equatable {
    var paths: [String]
}

struct HistoryItem: Codable, Equatable, Identifiable {
    var id: UUID
    var kind: HistoryItemKind
    var text: String?
    var image: ImageMeta?
    var file: FileMeta? = nil
    var timestamp: Date
}

final class HistoryStore {
    private let settings: SettingsStore
    let directory: URL
    let imagesDirectory: URL
    let thumbsDirectory: URL
    private let historyURL: URL
    private let fileManager = FileManager.default
    private let imageQueue = DispatchQueue(label: "TinyPaste.image", qos: .utility)
    private let persistQueue = DispatchQueue(label: "TinyPaste.persist", qos: .utility)
    /// 单条文件记录最多保存的路径数量，避免一次复制海量文件撑大内存和 history.json。
    static let maxFilesPerEntry = 200
    private var saveWorkItem: DispatchWorkItem?
    private var generation = 0

    /// 正在后台处理的图片数量（最多 2 个，避免连续截图时把原图堆在内存里）。
    private(set) var pendingImageTasks = 0
    private(set) var items: [HistoryItem] = []

    init(settings: SettingsStore, directory: URL? = nil) {
        self.settings = settings
        self.directory = directory ?? Self.defaultDirectory()
        self.imagesDirectory = self.directory.appendingPathComponent("images", isDirectory: true)
        self.thumbsDirectory = self.directory.appendingPathComponent("thumbs", isDirectory: true)
        self.historyURL = self.directory.appendingPathComponent("history.json", isDirectory: false)
        createDirectories()
        load()
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return directory(in: base)
    }

    /// TinyPaste 的数据目录；首次启动时如果旧的 TinyClip 目录存在且新目录不存在，就整体迁移过来。
    static func directory(in base: URL) -> URL {
        let current = base.appendingPathComponent("TinyPaste", isDirectory: true)
        let legacy = base.appendingPathComponent("TinyClip", isDirectory: true)
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: current.path), fileManager.fileExists(atPath: legacy.path) {
            do {
                try fileManager.moveItem(at: legacy, to: current)
            } catch {
                // 迁移失败就继续用旧目录，至少不丢历史。
                return legacy
            }
        }
        return current
    }

    // MARK: - Queries

    var imageBytes: Int {
        items.reduce(0) { $0 + ($1.image?.byteSize ?? 0) }
    }

    func item(withID id: UUID) -> HistoryItem? {
        items.first { $0.id == id }
    }

    func imageURL(for item: HistoryItem) -> URL? {
        guard let image = item.image else { return nil }
        return imagesDirectory.appendingPathComponent(image.fileName)
    }

    func thumbURL(for item: HistoryItem) -> URL? {
        guard let image = item.image, let thumbName = image.thumbName else { return nil }
        return thumbsDirectory.appendingPathComponent(thumbName)
    }

    // MARK: - Mutations (main thread only)

    @discardableResult
    func addText(_ text: String) -> Bool {
        let byteCount = text.utf8.count
        guard byteCount > 0, byteCount <= settings.maxTextBytes,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

        if let index = items.firstIndex(where: { $0.kind == .text && $0.text == text }) {
            var item = items.remove(at: index)
            item.timestamp = Date()
            insertNewest(item)
        } else {
            let item = HistoryItem(id: UUID(), kind: .text, text: text, image: nil, timestamp: Date())
            insertNewest(item)
        }
        finishMutation()
        return true
    }

    /// 记录文件引用：只保存标准化后的绝对路径，不复制文件内容；同一路径列表去重并移到最前。
    @discardableResult
    func addFile(paths: [String]) -> Bool {
        var seen = Set<String>()
        var cleaned: [String] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normalized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
            guard seen.insert(normalized).inserted else { continue }
            cleaned.append(normalized)
            if cleaned.count >= Self.maxFilesPerEntry { break }
        }
        guard !cleaned.isEmpty else { return false }

        if let index = items.firstIndex(where: { $0.kind == .file && $0.file?.paths == cleaned }) {
            var item = items.remove(at: index)
            item.timestamp = Date()
            insertNewest(item)
        } else {
            let item = HistoryItem(id: UUID(), kind: .file, text: nil, image: nil,
                                   file: FileMeta(paths: cleaned), timestamp: Date())
            insertNewest(item)
        }
        finishMutation()
        return true
    }

    @discardableResult
    func addImage(_ data: Data, format: ClipboardImageFormat, timestamp: Date = Date()) -> Bool {
        guard !data.isEmpty, data.count <= settings.maxImageBytes else { return false }
        guard pendingImageTasks < 2 else { return false }

        pendingImageTasks += 1
        let startGeneration = generation
        let maxImageBytes = settings.maxImageBytes

        imageQueue.async { [weak self] in
            guard let self else { return }
            let processed: (png: Data, width: Int, height: Int, thumb: Data?, sha: String)? = autoreleasepool {
                guard let normalized = ImageStore.normalize(data: data, format: format),
                      normalized.pngData.count <= maxImageBytes else { return nil }
                let thumb = ImageStore.makeThumbnail(pngData: normalized.pngData, maxPixel: ImageStore.maxStoredThumbnailPixel)
                let digest = SHA256.hash(data: normalized.pngData)
                let sha = digest.map { String(format: "%02x", $0) }.joined()
                return (normalized.pngData, normalized.width, normalized.height, thumb, sha)
            }
            guard let processed else {
                DispatchQueue.main.async { [weak self] in self?.finishFailedImageTask() }
                return
            }

            let id = UUID()
            let fileName = "\(id.uuidString).png"
            let thumbName = processed.thumb == nil ? nil : "\(id.uuidString).png"
            do {
                try self.writePrivate(processed.png, to: self.imagesDirectory.appendingPathComponent(fileName))
                if let thumb = processed.thumb, let thumbName {
                    try self.writePrivate(thumb, to: self.thumbsDirectory.appendingPathComponent(thumbName))
                }
            } catch {
                try? self.fileManager.removeItem(at: self.imagesDirectory.appendingPathComponent(fileName))
                if let thumbName {
                    try? self.fileManager.removeItem(at: self.thumbsDirectory.appendingPathComponent(thumbName))
                }
                DispatchQueue.main.async { [weak self] in self?.finishFailedImageTask() }
                return
            }

            let meta = ImageMeta(fileName: fileName, thumbName: thumbName, pixelWidth: processed.width, pixelHeight: processed.height, byteSize: processed.png.count, sha256: processed.sha)
            DispatchQueue.main.async { [weak self] in
                self?.finishImage(id: id, meta: meta, timestamp: timestamp, startGeneration: startGeneration)
            }
        }
        return true
    }

    func touch(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: index)
        item.timestamp = Date()
        insertNewest(item)
        notifyAndSave()
    }

    func delete(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        deleteFiles(for: [removed])
        notifyAndSave()
    }

    func clear() {
        generation &+= 1
        let removed = items
        items.removeAll()
        guard !removed.isEmpty else { return }
        deleteFiles(for: removed)
        notifyAndSave()
    }

    /// 设置变更后立即按新上限裁剪，返回是否删除了条目。
    @discardableResult
    func applyLimits() -> Bool {
        let removed = Self.prune(&items, limits: settings.limits)
        guard !removed.isEmpty else { return false }
        deleteFiles(for: removed)
        notifyAndSave()
        return true
    }

    func previewRemoval(maxItems: Int, maxTextBytes: Int, maxImageBytes: Int, imageBudgetBytes: Int) -> Int {
        var copy = items
        let limits = HistoryLimits(maxItems: maxItems, maxTextBytes: maxTextBytes, maxImageBytes: maxImageBytes, imageBudgetBytes: imageBudgetBytes)
        return Self.prune(&copy, limits: limits).count
    }

    /// 按“单条上限 → 条数上限 → 图片总占用”的顺序裁剪，返回被移除的条目（保持从新到旧顺序）。
    static func prune(_ items: inout [HistoryItem], limits: HistoryLimits) -> [HistoryItem] {
        var removed: [HistoryItem] = []

        items = items.filter { item in
            let keep: Bool
            switch item.kind {
            case .text:
                keep = (item.text?.utf8.count ?? 0) <= limits.maxTextBytes
            case .image:
                keep = (item.image?.byteSize ?? 0) <= limits.maxImageBytes
            case .file:
                keep = !(item.file?.paths.isEmpty ?? true)
            }
            if !keep { removed.append(item) }
            return keep
        }

        if items.count > limits.maxItems {
            removed.append(contentsOf: items[limits.maxItems...])
            items.removeSubrange(limits.maxItems...)
        }

        var imageBytes = items.reduce(0) { $0 + ($1.image?.byteSize ?? 0) }
        while imageBytes > limits.imageBudgetBytes,
              let index = items.lastIndex(where: { $0.kind == .image }) {
            let item = items.remove(at: index)
            imageBytes -= item.image?.byteSize ?? 0
            removed.append(item)
        }
        return removed
    }

    // MARK: - Persistence

    func flush() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        let snapshot = items
        persistQueue.sync {
            writeSnapshot(snapshot)
        }
    }

    // MARK: - Private

    private func createDirectories() {
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        for url in [directory, imagesDirectory, thumbsDirectory] {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
        }
    }

    private func load() {
        guard fileManager.fileExists(atPath: historyURL.path) else { return }
        do {
            let data = try Data(contentsOf: historyURL)
            let decoded = try JSONDecoder().decode([HistoryItem].self, from: data)
            var loaded: [HistoryItem] = []
            for var item in decoded {
                switch item.kind {
                case .text:
                    guard let text = item.text, !text.isEmpty,
                          text.utf8.count <= settings.maxTextBytes,
                          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    item.image = nil
                    loaded.append(item)
                case .image:
                    guard let image = item.image, !image.fileName.isEmpty else { continue }
                    let url = imagesDirectory.appendingPathComponent(image.fileName)
                    guard fileManager.fileExists(atPath: url.path) else { continue }
                    item.text = nil
                    item.file = nil
                    loaded.append(item)
                case .file:
                    guard let paths = item.file?.paths, !paths.isEmpty else { continue }
                    item.text = nil
                    item.image = nil
                    loaded.append(item)
                }
            }
            items = loaded
            let removed = Self.prune(&items, limits: settings.limits)
            if !removed.isEmpty { deleteFiles(for: removed) }
            if removed.count > 0 || loaded.count != decoded.count {
                scheduleSave()
            }
        } catch {
            let backup = directory.appendingPathComponent("history.bad.json")
            try? fileManager.removeItem(at: backup)
            try? fileManager.moveItem(at: historyURL, to: backup)
            items = []
        }
    }

    private func finishImage(id: UUID, meta: ImageMeta, timestamp: Date, startGeneration: Int) {
        pendingImageTasks = max(0, pendingImageTasks - 1)
        guard startGeneration == generation, meta.byteSize <= settings.maxImageBytes else {
            removeImageFiles(name: meta.fileName, thumb: meta.thumbName)
            return
        }
        if let index = items.firstIndex(where: { $0.kind == .image && $0.image?.sha256 == meta.sha256 }) {
            removeImageFiles(name: meta.fileName, thumb: meta.thumbName)
            var existing = items.remove(at: index)
            existing.timestamp = timestamp
            insertNewest(existing)
        } else {
            insertNewest(HistoryItem(id: id, kind: .image, text: nil, image: meta, timestamp: timestamp))
        }
        finishMutation()
    }

    private func finishFailedImageTask() {
        pendingImageTasks = max(0, pendingImageTasks - 1)
    }

    private func insertNewest(_ item: HistoryItem) {
        let index = items.firstIndex { $0.timestamp < item.timestamp } ?? items.endIndex
        items.insert(item, at: index)
    }

    private func finishMutation() {
        let removed = Self.prune(&items, limits: settings.limits)
        if !removed.isEmpty { deleteFiles(for: removed) }
        notifyAndSave()
    }

    private func deleteFiles(for items: [HistoryItem]) {
        for item in items {
            guard let image = item.image else { continue }
            removeImageFiles(name: image.fileName, thumb: image.thumbName)
        }
    }

    private func removeImageFiles(name: String?, thumb: String?) {
        guard name != nil || thumb != nil else { return }
        let imagesDirectory = self.imagesDirectory
        let thumbsDirectory = self.thumbsDirectory
        let fileManager = self.fileManager
        imageQueue.async {
            if let name {
                try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(name))
            }
            if let thumb {
                try? fileManager.removeItem(at: thumbsDirectory.appendingPathComponent(thumb))
            }
        }
    }

    private func notifyAndSave() {
        NotificationCenter.default.post(name: .historyDidChange, object: self)
        scheduleSave()
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let snapshot = self.items
            self.persistQueue.async { [weak self] in
                self?.writeSnapshot(snapshot)
            }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func writeSnapshot(_ snapshot: [HistoryItem]) {
        do {
            let data = try JSONEncoder().encode(snapshot)
            try writePrivate(data, to: historyURL)
        } catch {
            // 持久化失败不能影响剪贴板主流程。
        }
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
