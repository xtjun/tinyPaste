import Foundation
import CoreGraphics

func formatByteCount(_ bytes: Int) -> String {
    if bytes < 1024 {
        return "\(max(0, bytes)) B"
    }
    let kilobytes = Double(bytes) / 1024
    if kilobytes < 1024 {
        return String(format: "%.0f KB", kilobytes)
    }
    let megabytes = kilobytes / 1024
    if megabytes >= 100 {
        return String(format: "%.0f MB", megabytes)
    }
    return String(format: "%.1f MB", megabytes)
}

/// 在 maxSide × maxSide 的方框内按原始宽高比缩放后的显示尺寸。
func aspectFitSize(pixelWidth: Int, pixelHeight: Int, maxSide: CGFloat) -> CGSize? {
    guard pixelWidth > 0, pixelHeight > 0, maxSide > 0 else { return nil }
    let width = CGFloat(pixelWidth)
    let height = CGFloat(pixelHeight)
    let scale = min(maxSide / width, maxSide / height)
    return CGSize(width: width * scale, height: height * scale)
}
