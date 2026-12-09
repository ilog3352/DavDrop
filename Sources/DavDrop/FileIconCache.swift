import AppKit
import Foundation
import UniformTypeIdentifiers

/// Lucide 风格极简线性图标与文件种类缓存（克制中性色，告别刺眼亮蓝与杂乱位图）
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private var iconByKey: [String: NSImage] = [:]
    private var kindByKey: [String: String] = [:]

    private init() {}

    func icon(for item: RemoteItem, size: CGFloat = 15) -> NSImage {
        let key = item.isDirectory ? "__folder__" : (item.fileExtension.isEmpty ? "__file__" : item.fileExtension)
        if let cached = iconByKey[key] {
            return cached
        }

        let symbolName = Self.symbolName(for: item)
        let weight: NSFont.Weight = item.isDirectory ? .medium : .regular
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(.init(hierarchicalColor: Self.tintColor(for: item)))

        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: item.name)?
            .withSymbolConfiguration(config)
            ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!

        iconByKey[key] = image
        return image
    }

    func kindDescription(for item: RemoteItem) -> String {
        if item.isDirectory { return "文件夹" }
        let ext = item.fileExtension
        let key = ext.isEmpty ? "__file__" : ext
        if let cached = kindByKey[key] { return cached }

        let kind: String
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext),
           let localized = utType.localizedDescription, !localized.isEmpty
        {
            kind = localized
        } else if !ext.isEmpty {
            kind = "\(ext.uppercased()) 文件"
        } else {
            kind = "文稿"
        }
        kindByKey[key] = kind
        return kind
    }

    private static func symbolName(for item: RemoteItem) -> String {
        if item.isDirectory { return "folder" }
        switch item.fileExtension {
        case "html", "htm": return "globe"
        case "js", "mjs", "cjs", "ts", "jsx", "tsx", "vue", "swift", "py", "go", "rs": return "chevron.left.forwardslash.chevron.right"
        case "css", "scss", "less": return "paintbrush"
        case "json", "yml", "yaml", "xml", "toml": return "curlybraces"
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico": return "photo"
        case "zip", "gz", "tar", "rar", "7z", "dmg": return "archivebox"
        case "md", "txt", "log": return "doc.text"
        case "pdf": return "doc.richtext"
        default: return "doc"
        }
    }

    private static func tintColor(for item: RemoteItem) -> NSColor {
        if item.isDirectory {
            return DS.nsInkPrimary
        }
        switch item.fileExtension {
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico":
            return NSColor(name: nil) { app in
                let isDark = app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark
                    ? NSColor(srgbRed: 0.45, green: 0.80, blue: 0.72, alpha: 1)
                    : NSColor(srgbRed: 0.08, green: 0.52, blue: 0.45, alpha: 1)
            }
        case "zip", "gz", "tar", "rar", "7z", "dmg":
            return NSColor(name: nil) { app in
                let isDark = app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark
                    ? NSColor(srgbRed: 0.90, green: 0.68, blue: 0.42, alpha: 1)
                    : NSColor(srgbRed: 0.72, green: 0.45, blue: 0.14, alpha: 1)
            }
        default:
            return DS.nsInkSecondary
        }
    }
}

private extension RemoteItem {
    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }
}
