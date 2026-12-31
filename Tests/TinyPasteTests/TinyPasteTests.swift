import Testing
import Foundation
import AppKit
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

private func makeJPEG(width: Int, height: Int) -> Data {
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
    context.setFillColor(CGColor(red: 0.2, green: 0.7, blue: 0.4, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { fatalError("无法创建测试图片") }

    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
        fatalError("无法创建 JPEG 输出")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("无法编码 JPEG") }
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
        #expect(store.showTextPreview)
        #expect(store.showImagePreview)
        #expect(store.captureImages)
        #expect(store.captureFiles)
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
        store.showTextPreview = false
        store.showImagePreview = false
        store.captureImages = false
        store.captureFiles = false

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.maxItems == 2000)
        #expect(reloaded.maxTextKB == 1024)
        #expect(reloaded.maxImageMB == 100)
        #expect(reloaded.imageBudgetMB == 5000)
        #expect(reloaded.thumbnailSize == 160)
        #expect(!reloaded.showThumbnails)
        #expect(reloaded.showMenuBarIcon)
        #expect(!reloaded.showTextPreview)
        #expect(!reloaded.showImagePreview)
        #expect(!reloaded.captureImages)
        #expect(!reloaded.captureFiles)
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
            showTextPreview: false,
            showImagePreview: false,
            captureImages: false,
            captureFiles: false,
            historyCombo: customHistory
        )
        store.apply(snapshot)
        #expect(counter.value == 1)
        #expect(store.snapshot == snapshot)
        #expect(store.maxTextBytes == 12 * 1024)
        #expect(store.imageBudgetBytes == 120 * 1024 * 1024)
        #expect(store.showMenuBarIcon)
        #expect(!store.showTextPreview)
        #expect(!store.showImagePreview)
        #expect(!store.captureImages)
        #expect(!store.captureFiles)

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
            showTextPreview: true,
            showImagePreview: true,
            captureImages: true,
            captureFiles: true,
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
        #expect(store.showTextPreview)
        #expect(store.showImagePreview)
        #expect(store.captureImages)
        #expect(store.captureFiles)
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

    @Test func finderCopiedImageFileReadsActualImage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let textURL = dir.appendingPathComponent("name.txt")
        try Data("PixPin_2026.png".utf8).write(to: textURL)
        let png = makePNG(width: 9, height: 7)
        let pngURL = dir.appendingPathComponent("PixPin_2026.png")
        try png.write(to: pngURL)
        let jpg = dir.appendingPathComponent("photo.jpg")
        try makeJPEG(width: 8, height: 6).write(to: jpg)

        let payload = try #require(ClipboardMonitor.imageFilePayload(in: [textURL, pngURL, jpg], maxBytes: 1_000_000))
        #expect(payload.format == .png)
        #expect(payload.data == png)
        let other = try #require(ClipboardMonitor.imageFilePayload(in: [jpg], maxBytes: 1_000_000))
        #expect(other.format == .other)
        let normalized = try #require(ImageStore.normalize(data: other.data, format: other.format))
        #expect(normalized.width == 8 && normalized.height == 6)
        #expect(ClipboardMonitor.imageFilePayload(in: [textURL], maxBytes: 1_000_000) == nil)
        #expect(ClipboardMonitor.imageFilePayload(in: [pngURL], maxBytes: png.count - 1) == nil)
        #expect(ClipboardMonitor.isImageFile(pngURL))
        #expect(ClipboardMonitor.isImageFile(jpg))
        #expect(!ClipboardMonitor.isImageFile(textURL))
        #expect(!ClipboardMonitor.isImageFile(dir))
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

    @Test func fileCaptureDedupePersistenceAndCap() throws {
        let fixture = Fixture()
        let (store, settings, directory) = fixture.makeStore { $0.maxItems = 10 }
        #expect(!store.addFile(paths: []))
        #expect(!store.addFile(paths: ["", "   "]))
        #expect(store.addFile(paths: ["/tmp/a.txt", "/tmp/b.pdf", "/tmp/a.txt"]))
        #expect(store.items.count == 1)
        #expect(store.items[0].kind == .file)
        #expect(store.items[0].text == nil && store.items[0].image == nil)
        #expect(store.items[0].file?.paths == ["/tmp/a.txt", "/tmp/b.pdf"])

        #expect(store.addText("note"))
        #expect(store.addFile(paths: ["/tmp/a.txt", "/tmp/b.pdf"]))
        #expect(store.items.count == 2)
        #expect(store.items[0].kind == .file)
        #expect(store.items[1].kind == .text)
        store.flush()

        let reloaded = HistoryStore(settings: settings, directory: directory)
        #expect(reloaded.items.count == 2)
        #expect(reloaded.items[0].kind == .file)
        #expect(reloaded.items[0].file?.paths == ["/tmp/a.txt", "/tmp/b.pdf"])

        let many = (0..<(HistoryStore.maxFilesPerEntry + 20)).map { "/tmp/file-\($0).txt" }
        #expect(reloaded.addFile(paths: many))
        #expect(reloaded.items.first?.file?.paths.count == HistoryStore.maxFilesPerEntry)
    }

    @Test func filePasteUsesFinderStyleFormat() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tinypaste-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileName = "财务自由指南.xlsx"
        let fileURL = directory.appendingPathComponent(fileName)
        try Data("x".utf8).write(to: fileURL)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("TinyPasteTestPaste-\(UUID().uuidString)"))
        #expect(PasteController.writeFiles(paths: [fileURL.path], to: pasteboard))
        let items = try #require(pasteboard.pasteboardItems)
        // 第一个条目承载文件名与图标，后面的条目承载文件 URL。
        #expect(items.count == 2)
        let textItem = items[0]
        #expect(textItem.types.contains(.string))
        #expect(textItem.types.contains(NSPasteboard.PasteboardType("public.utf16-external-plain-text")))
        let iconType = NSPasteboard.PasteboardType("com.apple.icns")
        #expect(textItem.types.contains(iconType))
        let icon = try #require(textItem.data(forType: iconType))
        #expect(icon.prefix(4) == Data("icns".utf8))
        #expect(textItem.string(forType: .string) == fileName)
        #expect(pasteboard.string(forType: .string) == fileName)
        let utf16 = try #require(textItem.data(forType: NSPasteboard.PasteboardType("public.utf16-external-plain-text")))
        #expect(utf16 == Data([0xFF, 0xFE]) + fileName.data(using: .utf16LittleEndian)!)
        #expect(items[1].types == [.fileURL])

        let urls = try #require(pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])
        #expect(urls.map(\.standardizedFileURL.path) == [fileURL.standardizedFileURL.path])
        let filenames = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String]
        #expect(filenames?.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == [fileURL.standardizedFileURL.path])
    }

    @Test func textForPasteTrimsLeadingAndTrailingNewlinesOnly() {
        #expect(PasteController.textForPaste("\nhello\n") == "hello")
        #expect(PasteController.textForPaste("\r\nline1\nline2\r\n") == "line1\nline2")
        #expect(PasteController.textForPaste("\n\n  indented\n\n") == "  indented")
        #expect(PasteController.textForPaste("keep\n\ninner\nblank") == "keep\n\ninner\nblank")
        #expect(PasteController.textForPaste("trailing spaces  \n") == "trailing spaces  ")
        #expect(PasteController.textForPaste("no newlines") == "no newlines")
    }

    @Test func fileAccessCheckIgnoresMissingAndAcceptsReadableFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tinypaste-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: file)
        let missing = directory.appendingPathComponent("missing.txt")
        #expect(PasteController.inaccessibleFilePaths([file.path, directory.path, missing.path]).isEmpty)
    }

    @Test func filePasteMultipleSkipsMissingAndRejectsEmpty() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tinypaste-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("a.txt")
        let second = directory.appendingPathComponent("b.pdf")
        let missing = directory.appendingPathComponent("missing.txt")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("TinyPasteTestMulti-\(UUID().uuidString)"))
        #expect(PasteController.writeFiles(paths: [first.path, missing.path, second.path], to: pasteboard))
        let items = try #require(pasteboard.pasteboardItems)
        #expect(items.count == 3)
        #expect(items.first?.string(forType: .string) == "b.pdf")
        let urls = try #require(pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])
        #expect(Set(urls.map(\.standardizedFileURL.path)) == Set([first.standardizedFileURL.path, second.standardizedFileURL.path]))
        #expect(!PasteController.writeFiles(paths: [missing.path], to: pasteboard))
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
