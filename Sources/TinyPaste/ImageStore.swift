import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ClipboardImageFormat: Equatable {
    case png
    case tiff
    /// 其他图片格式（来自访达复制的 jpg/heic 等文件），统一解码后转 PNG。
    case other
}

struct ProcessedImage {
    let pngData: Data
    let width: Int
    let height: Int
}

enum ImageStore {
    /// 落盘缩略图的最大像素边长，足够覆盖设置里最大的缩略图显示尺寸（@2x）。
    static let maxStoredThumbnailPixel = 320

    /// 把剪贴板图片规范化为 PNG。PNG 直接复用原始字节，TIFF 等其他格式转成 PNG。
    static func normalize(data: Data, format: ClipboardImageFormat) -> ProcessedImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }

        if format == .png,
           let type = CGImageSourceGetType(source),
           UTType(type as String)?.conforms(to: .png) == true,
           let size = pixelSize(of: source) {
            return ProcessedImage(pngData: data, width: size.width, height: size.height)
        }

        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              let png = encodePNG(image) else { return nil }
        return ProcessedImage(pngData: png, width: image.width, height: image.height)
    }

    static func makeThumbnail(pngData: Data, maxPixel: Int = maxStoredThumbnailPixel) -> Data? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = thumbnail(from: source, maxPixel: maxPixel) else { return nil }
        return encodePNG(cgImage)
    }

    static func loadThumbnail(url: URL, maxPixel: Int = maxStoredThumbnailPixel) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(from: source, maxPixel: maxPixel)
    }

    /// 仅在目标 App 明确索要 TIFF 时才从 PNG 文件转换。
    static func tiffData(fromPNG data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    // MARK: - Helpers

    private static func thumbnail(from source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func pixelSize(of source: CGImageSource) -> (width: Int, height: Int)? {
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?,
           let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
           let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
           width > 0, height > 0 {
            return (width, height)
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return (image.width, image.height)
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
