import Foundation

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
