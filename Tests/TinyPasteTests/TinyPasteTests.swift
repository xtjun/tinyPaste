import Testing
import Foundation
import Carbon
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import TinyPaste

// MARK: - Helpers

private func makePNG(width: Int, height: Int, red: CGFloat = 0.9) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("无法创建位图上下文") }
    context.setFillColor(CGColor(red: red, green: 0.25, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { fatalError("无法创建测试图片") }

    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("无法创建 PNG 输出")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("无法编码 PNG") }
    return output as Data
}

private func makeTIFF(width: Int, height: Int) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("无法创建位图上下文") }
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { fatalError("无法创建测试图片") }

    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, 1, nil) else {
        fatalError("无法创建 TIFF 输出")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("无法编码 TIFF") }
    return output as Data
}

private func imageSize(of data: Data) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?,
          let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
          let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue else { return nil }
    return (width, height)
}

private struct WaitTimeout: Error {}

@MainActor
private func waitUntil(timeout: TimeInterval = 4, _ condition: @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= deadline { throw WaitTimeout() }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

private func directoryFileCount(_ url: URL) -> Int {
    (try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? -1
}

private final class Fixture {
    private var suites: [String] = []
    private var directories: [URL] = []

    func makeSettings(_ configure: (SettingsStore) -> Void = { _ in }) -> SettingsStore {
        let suite = "TinyPasteTests-\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let settings = SettingsStore(defaults: defaults)
        configure(settings)
        return settings
    }

    func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TinyPasteTests-\(UUID().uuidString)", isDirectory: true)
        directories.append(directory)
        return directory
    }

    func makeStore(configure: (SettingsStore) -> Void = { _ in }, directory: URL? = nil) -> (HistoryStore, SettingsStore, URL) {
        let settings = makeSettings(configure)
        let dir = directory ?? makeDirectory()
        return (HistoryStore(settings: settings, directory: dir), settings, dir)
    }

    deinit {
        for suite in suites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

// MARK: - Settings

@Suite struct SettingsStoreTests {
    @Test func defaults() {
        let fixture = Fixture()
        let store = fixture.makeSettings()
        #expect(store.maxItems == 200)
        #expect(store.maxTextKB == 64)
        #expect(store.maxImageMB == 20)
        #expect(store.imageBudgetMB == 300)
        #expect(store.thumbnailSize == 64)
        #expect(store.showThumbnails)
        #expect(!store.showMenuBarIcon)
        #expect(store.historyCombo == KeyCombo(keyCode: 9, modifiers: [.option]))
        #expect(KeyCombo.defaultHistory.displayString == "⌥V")
        #expect(store.worstCaseTextBytes == 200 * 64 * 1024)
    }

    @Test func clampingAndPersistence() {
        let suite = "TinyPasteSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        store.maxItems = 1
        #expect(store.maxItems == 10)
        store.maxItems = 99999
        #expect(store.maxItems == 2000)

        store.maxTextKB = 0
        #expect(store.maxTextKB == 1)
        store.maxTextKB = 99999
        #expect(store.maxTextKB == 1024)

        store.maxImageMB = 0
        #expect(store.maxImageMB == 1)
        store.maxImageMB = 99999
        #expect(store.maxImageMB == 100)

        store.imageBudgetMB = 1
        #expect(store.imageBudgetMB == 50)
        store.imageBudgetMB = 99999
        #expect(store.imageBudgetMB == 5000)
        store.thumbnailSize = 1
        #expect(store.thumbnailSize == 32)
        store.thumbnailSize = 99999
        #expect(store.thumbnailSize == 160)
        store.showThumbnails = false
        store.showMenuBarIcon = true

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.maxItems == 2000)
        #expect(reloaded.maxTextKB == 1024)
        #expect(reloaded.maxImageMB == 100)
        #expect(reloaded.imageBudgetMB == 5000)
        #expect(reloaded.thumbnailSize == 160)
        #expect(!reloaded.showThumbnails)
        #expect(reloaded.showMenuBarIcon)
    }

    @Test func hotkeyPersistence() {
        let suite = "TinyPasteSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        let customHistory = KeyCombo(keyCode: 8, modifiers: [.command, .shift])
        store.updateHotkey(customHistory)

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.historyCombo == customHistory)

        store.updateHotkey(nil)
        let afterClear = SettingsStore(defaults: defaults)
        #expect(afterClear.historyCombo == nil)
    }

    @Test func hotkeyValidation() {
        let combo = KeyCombo(keyCode: 9, modifiers: [.option])
        #expect(SettingsStore.validateHotkey(nil) == .empty)
        #expect(SettingsStore.validateHotkey(KeyCombo(keyCode: 9, modifiers: [])) == .missingModifier)
        #expect(SettingsStore.validateHotkey(combo) == nil)
    }

    @Test func keyComboDisplay() {
        #expect(KeyCombo.defaultHistory.displayString == "⌥V")
        #expect(KeyCombo(keyCode: 9, modifiers: [.control, .option]).displayString == "⌃⌥V")
        #expect(KeyCombo(keyCode: 43, modifiers: [.shift, .command]).displayString == "⇧⌘,")
        #expect(KeyCombo(keyCode: 49, modifiers: [.command]).displayString == "⌘Space")
    }

    @Test func atomicApplyClampsAndNotifiesOnce() {
        let suite = "TinyPasteTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        final class Counter: @unchecked Sendable { var value = 0 }
        let counter = Counter()
        let store = SettingsStore(defaults: defaults)
        let token = NotificationCenter.default.addObserver(forName: .settingsDidChange, object: store, queue: nil) { _ in
            counter.value += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let customHistory = KeyCombo(keyCode: 8, modifiers: [.command, .shift])
        let snapshot = SettingsSnapshot(
            maxItems: 50,
            maxTextKB: 12,
            maxImageMB: 5,
            imageBudgetMB: 120,
            thumbnailSize: 80,
            showThumbnails: false,
            showMenuBarIcon: true,
            historyCombo: customHistory
        )
        store.apply(snapshot)
        #expect(counter.value == 1)
        #expect(store.snapshot == snapshot)
        #expect(store.maxTextBytes == 12 * 1024)
        #expect(store.imageBudgetBytes == 120 * 1024 * 1024)
        #expect(store.showMenuBarIcon)

        // 相同值不发送通知。
        store.apply(snapshot)
        #expect(counter.value == 1)

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.snapshot == snapshot)

        store.apply(SettingsSnapshot(
            maxItems: 99999,
            maxTextKB: 0,
            maxImageMB: 500,
            imageBudgetMB: 1,
            thumbnailSize: 9999,
            showThumbnails: true,
            showMenuBarIcon: false,
            historyCombo: nil
        ))
        #expect(counter.value == 2)
        #expect(store.maxItems == 2000)
        #expect(store.maxTextKB == 1)
        #expect(store.maxImageMB == 100)
        #expect(store.imageBudgetMB == 50)
        #expect(store.thumbnailSize == 160)
        #expect(store.showThumbnails)
        #expect(!store.showMenuBarIcon)
        #expect(store.historyCombo == nil)
    }

    @Test func legacyDefaultsMigrationCopiesKnownKeysOnly() {
        let suite = "TinyPasteTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let domain: [String: Any] = [
            "maxItems": 50,
            "showThumbnails": false,
            "historyKeyCode": 8,
            "historyModifiers": 1 << 3,
            "unknownKey": "x"
        ]
        SettingsStore.migrateLegacyDefaults(domain: domain, into: defaults)
        let store = SettingsStore(defaults: defaults)
        #expect(store.maxItems == 50)
        #expect(!store.showThumbnails)
        #expect(store.historyCombo == KeyCombo(keyCode: 8, modifiers: [.command]))
        #expect(defaults.object(forKey: "unknownKey") == nil)

        // 新域里已有的值不会被旧配置覆盖。
        SettingsStore.migrateLegacyDefaults(domain: ["maxItems": 99], into: defaults)
        #expect(store.maxItems == 50)
    }

    @Test func byteFormatting() {
        #expect(formatByteCount(512) == "512 B")
        #expect(formatByteCount(2048) == "2 KB")
        #expect(formatByteCount(13_107_200) == "12.5 MB")
        #expect(formatByteCount(209_715_200) == "200 MB")
    }

    @Test func aspectFitThumbnailSize() throws {
        let wide = try #require(aspectFitSize(pixelWidth: 1722, pixelHeight: 224, maxSide: 64))
        #expect(abs(wide.width - 64) < 0.001)
        #expect(abs(wide.height - 64 * 224.0 / 1722.0) < 0.001)

        let tall = try #require(aspectFitSize(pixelWidth: 224, pixelHeight: 1722, maxSide: 64))
        #expect(abs(tall.width - 64 * 224.0 / 1722.0) < 0.001)
        #expect(abs(tall.height - 64) < 0.001)

        let square = try #require(aspectFitSize(pixelWidth: 100, pixelHeight: 100, maxSide: 64))
        #expect(square == CGSize(width: 64, height: 64))

        #expect(aspectFitSize(pixelWidth: 0, pixelHeight: 100, maxSide: 64) == nil)
        #expect(aspectFitSize(pixelWidth: 100, pixelHeight: 0, maxSide: 64) == nil)
        #expect(aspectFitSize(pixelWidth: 100, pixelHeight: 100, maxSide: 0) == nil)
    }
}

// MARK: - Launch origin

@Suite struct LaunchOriginTests {
    @Test func detectsLoginItemLaunch() {
        let openID = UInt32(kAEOpenApplication)
        let loginCode = UInt32(keyAELaunchedAsLogInItem)
        func info(eventID: UInt32 = openID, direct: Bool = false, propEnum: UInt32? = nil, propDirect: Bool = false) -> LaunchOrigin.EventInfo {
            LaunchOrigin.EventInfo(
                eventID: eventID,
                hasLoginItemKeyword: direct,
                propDataEnumCode: propEnum,
                propDataHasLoginItemKeyword: propDirect
            )
        }

        #expect(!LaunchOrigin.isLoginItemLaunch(nil))
        #expect(!LaunchOrigin.isLoginItemLaunch(info()))
        #expect(LaunchOrigin.isLoginItemLaunch(info(direct: true)))
        #expect(LaunchOrigin.isLoginItemLaunch(info(propEnum: loginCode)))
        #expect(LaunchOrigin.isLoginItemLaunch(info(propDirect: true)))
        #expect(!LaunchOrigin.isLoginItemLaunch(info(propEnum: 0)))
        #expect(!LaunchOrigin.isLoginItemLaunch(info(eventID: UInt32(kAEReopenApplication), direct: true, propEnum: loginCode, propDirect: true)))
    }

    @Test func loginItemEffectiveStates() {
        #expect(LaunchAtLogin.isEffectivelyEnabled(.enabled))
        #expect(LaunchAtLogin.isEffectivelyEnabled(.requiresApproval))
        #expect(!LaunchAtLogin.isEffectivelyEnabled(.notRegistered))
        #expect(!LaunchAtLogin.isEffectivelyEnabled(.notFound))
    }
}

// MARK: - Image helpers

@Suite struct ImageStoreTests {
    @Test func tiffNormalizesToPNG() throws {
        let tiff = makeTIFF(width: 12, height: 7)
        let normalized = try #require(ImageStore.normalize(data: tiff, format: .tiff))
        #expect(normalized.width == 12)
        #expect(normalized.height == 7)
        let source = try #require(CGImageSourceCreateWithData(normalized.pngData as CFData, nil))
        let type = try #require(CGImageSourceGetType(source))
        #expect(UTType(type as String)?.conforms(to: .png) == true)
    }

    @Test func thumbnailDownsamples() throws {
        let png = makePNG(width: 200, height: 100)
        let thumbnail = try #require(ImageStore.makeThumbnail(pngData: png, maxPixel: 96))
        let size = try #require(imageSize(of: thumbnail))
        #expect(max(size.width, size.height) <= 96)
        #expect(max(size.width, size.height) >= 95)
        #expect(size.width * 100 == size.height * 200)
    }

    @Test func normalizeRejectsGarbage() {
        #expect(ImageStore.normalize(data: Data("not an image".utf8), format: .png) == nil)
    }
}

// MARK: - History store

@Suite(.serialized) @MainActor
struct HistoryStoreTests {
    private func waitForImage(_ store: HistoryStore, count: Int? = nil) async throws {
        try await waitUntil {
            store.pendingImageTasks == 0 && (count == nil || store.items.count == count)
        }
    }

    @Test func textDedupeAndOrder() {
        let fixture = Fixture()
        let (store, _, _) = fixture.makeStore()
        #expect(store.addText("A"))
        #expect(store.addText("B"))
        #expect(store.addText("A"))
        #expect(store.items.map { $0.text } == ["A", "B"])
        #expect(store.items.first?.kind == .text)
    }

    @Test func textRejectsBlankAndOversized() {
        let fixture = Fixture()
        let (store, _, _) = fixture.makeStore { $0.maxTextKB = 1 }
        #expect(!store.addText(""))
        #expect(!store.addText("  \n\t  "))
        #expect(!store.addText(String(repeating: "a", count: 1025)))
        #expect(store.addText(String(repeating: "a", count: 1024)))
        #expect(store.items.count == 1)
    }

    @Test func textCountLimitAndPersistence() throws {
        let fixture = Fixture()
        let (store, _, directory) = fixture.makeStore { $0.maxItems = 10 }
        for index in 0..<12 {
            #expect(store.addText("item-\(index)"))
        }
        #expect(store.items.count == 10)
        #expect(store.items.first?.text == "item-11")
        #expect(store.items.last?.text == "item-2")
        store.flush()

        let historyURL = directory.appendingPathComponent("history.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: historyURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let settings = fixture.makeSettings { $0.maxItems = 10 }
        let reloaded = HistoryStore(settings: settings, directory: directory)
        #expect(reloaded.items.map { $0.text } == store.items.map { $0.text })
    }

    @Test func corruptHistoryIsBackedUp() {
        let fixture = Fixture()
        let settings = fixture.makeSettings()
        let directory = fixture.makeDirectory()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data("not json".utf8).write(to: directory.appendingPathComponent("history.json"))

        let store = HistoryStore(settings: settings, directory: directory)
        #expect(store.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("history.bad.json").path))
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("history.json").path))
    }

    @Test func pruneTextLimitCountAndImageBudget() {
        let now = Date(timeIntervalSince1970: 5000)
        let old = Date(timeIntervalSince1970: 1000)
        let textShort = HistoryItem(id: UUID(), kind: .text, text: "short", image: nil, timestamp: now)
        let textLong = HistoryItem(id: UUID(), kind: .text, text: "0123456789abcdef", image: nil, timestamp: now.addingTimeInterval(-1))
        func image(_ bytes: Int) -> HistoryItem {
            HistoryItem(
                id: UUID(),
                kind: .image,
                text: nil,
                image: ImageMeta(fileName: UUID().uuidString, thumbName: nil, pixelWidth: 10, pixelHeight: 10, byteSize: bytes, sha256: UUID().uuidString),
                timestamp: old
            )
        }
        let imageNew = image(80)
        let imageMid = image(80)
        let imageOld = image(80)

        var items = [textShort, textLong, imageNew, imageMid, imageOld]
        var removed = HistoryStore.prune(&items, limits: HistoryLimits(maxItems: 4, maxTextBytes: 8, maxImageBytes: 100, imageBudgetBytes: 1000))
        #expect(removed.map { $0.id } == [textLong.id])
        #expect(items.map { $0.id } == [textShort.id, imageNew.id, imageMid.id, imageOld.id])

        removed = HistoryStore.prune(&items, limits: HistoryLimits(maxItems: 3, maxTextBytes: 100, maxImageBytes: 100, imageBudgetBytes: 1000))
        #expect(removed.map { $0.id } == [imageOld.id])

        items = [textShort, imageNew, imageMid, imageOld]
        removed = HistoryStore.prune(&items, limits: HistoryLimits(maxItems: 10, maxTextBytes: 100, maxImageBytes: 100, imageBudgetBytes: 150))
        #expect(Set(removed.map { $0.id }) == Set([imageMid.id, imageOld.id]))
        #expect(items.map { $0.id } == [textShort.id, imageNew.id])
    }

    @Test func previewRemovalDoesNotMutate() {
        let fixture = Fixture()
        let (store, _, _) = fixture.makeStore { $0.maxItems = 10 }
        for index in 0..<10 { _ = store.addText("item-\(index)") }
        let preview = store.previewRemoval(maxItems: 5, maxTextBytes: 64 * 1024, maxImageBytes: 20 * 1024 * 1024, imageBudgetBytes: 300 * 1024 * 1024)
        #expect(preview == 5)
        #expect(store.items.count == 10)
    }

    @Test func imageCaptureDedupeAndThumbnail() async throws {
        let fixture = Fixture()
        let (store, _, _) = fixture.makeStore()
        let png = makePNG(width: 4, height: 2)
        #expect(store.addImage(png, format: .png))
        try await waitForImage(store, count: 1)
        let first = try #require(store.items.first)
        let meta = try #require(first.image)
        #expect(first.kind == .image)
        #expect(meta.pixelWidth == 4)
        #expect(meta.pixelHeight == 2)
        #expect(meta.byteSize == png.count)
        #expect(!meta.sha256.isEmpty)
        #expect(meta.thumbName != nil)
        #expect(directoryFileCount(store.imagesDirectory) == 1)
        #expect(directoryFileCount(store.thumbsDirectory) == 1)
        let imageURL = try #require(store.imageURL(for: first))
        let thumbURL = try #require(store.thumbURL(for: first))
        #expect(FileManager.default.fileExists(atPath: imageURL.path))
        #expect(FileManager.default.fileExists(atPath: thumbURL.path))

        #expect(store.addImage(png, format: .png))
        try await waitForImage(store, count: 1)
        try await waitUntil {
            directoryFileCount(store.imagesDirectory) == 1 && directoryFileCount(store.thumbsDirectory) == 1
        }
        #expect(store.items.count == 1)
    }

    @Test func imageOversizeIsRejectedSynchronously() {
        let fixture = Fixture()
        let (store, settings, _) = fixture.makeStore { $0.maxImageMB = 1 }
        let data = Data(count: settings.maxImageBytes + 1)
        #expect(!store.addImage(data, format: .png))
        #expect(store.pendingImageTasks == 0)
        #expect(store.items.isEmpty)
    }

    @Test func countLimitDeletesEvictedImageFiles() async throws {
        let fixture = Fixture()
        let (store, _, _) = fixture.makeStore { $0.maxItems = 10 }
        #expect(store.addImage(makePNG(width: 3, height: 3), format: .png, timestamp: Date(timeIntervalSince1970: 100)))
        try await waitForImage(store, count: 1)
        for index in 0..<10 {
            #expect(store.addText("text-\(index)"))
        }
        #expect(store.items.count == 10)
        #expect(!store.items.contains { $0.kind == .image })
        try await waitUntil {
            directoryFileCount(store.imagesDirectory) == 0 && directoryFileCount(store.thumbsDirectory) == 0
        }
    }

    @Test func clearDeletesImageFilesAndPersistsEmpty() async throws {
        let fixture = Fixture()
        let (store, _, directory) = fixture.makeStore()
        #expect(store.addImage(makePNG(width: 5, height: 5), format: .png))
        try await waitForImage(store, count: 1)
        #expect(store.addText("hello"))
        store.clear()
        #expect(store.items.isEmpty)
        try await waitUntil {
            directoryFileCount(store.imagesDirectory) == 0 && directoryFileCount(store.thumbsDirectory) == 0
        }
        store.flush()

        let settings = fixture.makeSettings()
        let reloaded = HistoryStore(settings: settings, directory: directory)
        #expect(reloaded.items.isEmpty)
    }

    @Test func missingImageFileIsDroppedOnLoad() async throws {
        let fixture = Fixture()
        let settings = fixture.makeSettings()
        let directory = fixture.makeDirectory()
        let store = HistoryStore(settings: settings, directory: directory)
        #expect(store.addImage(makePNG(width: 2, height: 2), format: .png))
        try await waitForImage(store, count: 1)
        store.flush()
        let imageURL = try #require(store.imageURL(for: store.items[0]))
        try FileManager.default.removeItem(at: imageURL)

        let reloaded = HistoryStore(settings: settings, directory: directory)
        #expect(reloaded.items.isEmpty)
    }

    @Test func legacyDataDirectoryMigratesToTinyPaste() throws {
        let fixture = Fixture()
        let base = fixture.makeDirectory()
        let legacy = base.appendingPathComponent("TinyClip", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("history.json"))

        let resolved = HistoryStore.directory(in: base)
        #expect(resolved.lastPathComponent == "TinyPaste")
        #expect(FileManager.default.fileExists(atPath: resolved.appendingPathComponent("history.json").path))
        #expect(!FileManager.default.fileExists(atPath: legacy.path))

        // 新目录已存在时不动旧目录。
        let otherBase = fixture.makeDirectory()
        let existingNew = otherBase.appendingPathComponent("TinyPaste", isDirectory: true)
        let old = otherBase.appendingPathComponent("TinyClip", isDirectory: true)
        try FileManager.default.createDirectory(at: existingNew, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        #expect(HistoryStore.directory(in: otherBase) == existingNew)
        #expect(FileManager.default.fileExists(atPath: old.path))
    }

    @Test func applyLimitsLeavesShortTextUntouched() {
        let fixture = Fixture()
        let (store, settings, _) = fixture.makeStore { $0.maxItems = 10 }
        for index in 0..<10 { _ = store.addText("item-\(index)") }
        settings.maxTextKB = 1
        #expect(!store.applyLimits())
        #expect(store.items.count == 10)
        #expect(store.items.first?.text == "item-9")
    }
}
