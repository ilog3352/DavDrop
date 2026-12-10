import AppKit
import Foundation
import UniformTypeIdentifiers

/// macOS 原生访达文件/文件夹图标与文件种类缓存
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private var iconByKey: [String: NSImage] = [:]
    private var kindByKey: [String: String] = [:]

    private init() {}

    func icon(for item: RemoteItem, size: CGFloat = 16) -> NSImage {
        let ext = item.fileExtension
        let key = item.isDirectory ? "__folder__:\(Int(size))" : "\(ext.isEmpty ? "__file__" : ext):\(Int(size))"
        if let cached = iconByKey[key] {
            return cached
        }

        let raw: NSImage
        if item.isDirectory {
            raw = NSWorkspace.shared.icon(for: .folder)
        } else if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
            raw = NSWorkspace.shared.icon(for: utType)
        } else {
            raw = NSWorkspace.shared.icon(for: .data)
        }

        let image = (raw.copy() as? NSImage) ?? raw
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
