import AppKit
import Foundation
import UniformTypeIdentifiers

/// 缓存 macOS 原生彩色文件/文件夹图标与本地化种类名称（与访达一致，一眼区分文件类型）
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private var iconByKey: [String: NSImage] = [:]
    private var kindByKey: [String: String] = [:]

    private init() {}

    func icon(for item: RemoteItem, size: CGFloat = 16) -> NSImage {
        let ext = item.fileExtension
        let key = (item.isDirectory ? "__folder__" : (ext.isEmpty ? "__file__" : ext)) + "@\(size)"
        if let cached = iconByKey[key] {
            return cached
        }

        let type: UTType = item.isDirectory ? .folder : (UTType(filenameExtension: ext) ?? .data)
        // NSWorkspace 返回共享实例，复制后再改尺寸，避免影响其他调用方
        let image = NSWorkspace.shared.icon(for: type).copy() as! NSImage
        image.size = NSSize(width: size, height: size)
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
}

private extension RemoteItem {
    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }
}
