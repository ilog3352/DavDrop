import AppKit
import Foundation
import UniformTypeIdentifiers

/// 缓存 macOS 原生文件/文件夹彩色图标与本地化种类名称（O(1) 读取，保证万级列表 120fps 流畅滚动）
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()

    private var iconByKey: [String: NSImage] = [:]
    private var kindByKey: [String: String] = [:]

    private init() {}

    func icon(for item: RemoteItem, size: CGFloat = 16) -> NSImage {
        let key = item.isDirectory ? "__folder__" : ((item.name as NSString).pathExtension.lowercased().ifEmpty("__file__"))
        if let cached = iconByKey[key] {
            let copy = cached.copy() as? NSImage ?? cached
            copy.size = NSSize(width: size, height: size)
            return copy
        }

        let image: NSImage
        if item.isDirectory {
            image = NSWorkspace.shared.icon(for: .folder)
        } else {
            let ext = (item.name as NSString).pathExtension.lowercased()
            if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
                image = NSWorkspace.shared.icon(for: utType)
            } else {
                image = NSWorkspace.shared.icon(for: .data)
            }
        }
        iconByKey[key] = image
        let copy = image.copy() as? NSImage ?? image
        copy.size = NSSize(width: size, height: size)
        return copy
    }

    func kindDescription(for item: RemoteItem) -> String {
        if item.isDirectory { return "文件夹" }
        let ext = (item.name as NSString).pathExtension.lowercased()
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

private extension String {
    func ifEmpty(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}
