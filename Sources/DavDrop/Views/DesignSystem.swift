import AppKit
import SwiftUI

/// DavDrop 精致中性色设计系统（浅色：微冷白顶栏 + 纯白画布 + 墨黑主按钮；深色：深炭黑画布 + 细腻描边）
enum DS {
    static let radiusSmall: CGFloat = 7
    static let radiusMedium: CGFloat = 10
    static let radiusLarge: CGFloat = 14

    // MARK: - 自适应浅/深色 AppKit 颜色（供 NSOutlineView 等原生控件同步复用）

    static let nsCanvas = dynamicColor(light: 0xFFFFFF, dark: 0x0F1115)
    static let nsChrome = dynamicColor(light: 0xF8F9FB, dark: 0x15171C)
    static let nsHeaderBg = dynamicColor(light: 0xFAFBFD, dark: 0x13151A)
    static let nsInkPrimary = dynamicColor(light: 0x111827, dark: 0xF3F4F6)
    static let nsInkSecondary = dynamicColor(light: 0x525866, dark: 0x9CA3AF)
    static let nsInkMuted = dynamicColor(light: 0x868C98, dark: 0x6B7280)
    static let nsBorder = dynamicAlphaColor(lightHex: 0x0F172A, lightAlpha: 0.08, darkHex: 0xFFFFFF, darkAlpha: 0.075)

    // MARK: - SwiftUI 语义色

    static let surfaceCanvas = Color(nsColor: nsCanvas)
    static let surfaceChrome = Color(nsColor: nsChrome)
    static let surfaceElevated = Color(nsColor: dynamicColor(light: 0xFFFFFF, dark: 0x181B21))
    static let surfaceHover = Color(nsColor: dynamicColor(light: 0xF9FAFC, dark: 0x1F232B))
    static let surfaceField = Color(nsColor: dynamicColor(light: 0xFFFFFF, dark: 0x111318))
    static let surfaceSubtle = Color(nsColor: dynamicColor(light: 0xF2F4F8, dark: 0x1D2028))

    static let primaryActionBg = Color(nsColor: dynamicColor(light: 0x18181B, dark: 0xF4F4F5))
    static let primaryActionFg = Color(nsColor: dynamicColor(light: 0xFFFFFF, dark: 0x111318))

    static let inkPrimary = Color(nsColor: nsInkPrimary)
    static let inkSecondary = Color(nsColor: nsInkSecondary)
    static let inkMuted = Color(nsColor: nsInkMuted)

    static let hairline = Color(nsColor: nsBorder)
    static let hairlineStrong = Color(nsColor: dynamicAlphaColor(lightHex: 0x0F172A, lightAlpha: 0.14, darkHex: 0xFFFFFF, darkAlpha: 0.14))

    static let accentIndigo = Color(nsColor: dynamicColor(light: 0x4F46E5, dark: 0x818CF8))

    private static func dynamicColor(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return hexColor(isDark ? dark : light, alpha: 1.0)
        }
    }

    private static func dynamicAlphaColor(lightHex: UInt32, lightAlpha: CGFloat, darkHex: UInt32, darkAlpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? hexColor(darkHex, alpha: darkAlpha) : hexColor(lightHex, alpha: lightAlpha)
        }
    }

    private static func hexColor(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

/// 丝滑按压缩放交互样式（提供轻微的物理按压反馈）
struct TactileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// 高质感主操作按钮（浅色墨黑、深色亮白，带按压微缩放手感，绝不挤压截断）
struct PrimaryPillButton: View {
    let systemImage: String
    let title: String
    var help: String = ""
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
            }
            .foregroundStyle(DS.primaryActionFg)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous)
                    .fill(DS.primaryActionBg.opacity(isHovered ? 0.86 : 1.0))
            )
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        }
        .buttonStyle(TactileButtonStyle())
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .help(help.isEmpty ? title : help)
    }
}

/// 轻透明柔光悬停 + 丝滑按压反馈的精简工具栏按钮（告别生硬白框跳变）
struct ChromeIconButton: View {
    let systemImage: String
    var title: String? = nil
    var trailingImage: String? = nil
    var tint: Color = DS.inkPrimary
    var isActive: Bool = false
    var isDisabled: Bool = false
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize()
                }
                if let trailingImage {
                    Image(systemName: trailingImage)
                        .font(.system(size: 10.5, weight: .semibold))
                }
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, title == nil ? 7.5 : 9)
            .frame(height: 28)
            .background(backgroundFill, in: RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle())
        .fixedSize()
        .disabled(isDisabled)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .help(help)
        .accessibilityLabel(title ?? help)
    }

    private var foregroundColor: Color {
        if isDisabled { return DS.inkMuted.opacity(0.42) }
        if isActive { return tint }
        return isHovered ? DS.inkPrimary : DS.inkSecondary
    }

    private var backgroundFill: Color {
        if isDisabled { return .clear }
        if isActive { return tint.opacity(0.12) }
        if isHovered { return Color.primary.opacity(0.065) }
        return .clear
    }
}

/// 精致弹性胶囊分段控件
struct PillSegmentControl<Option: Identifiable & Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var icon: ((Option) -> String)? = nil

    @Namespace private var pillNS

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = selection == option
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let iconName = icon?(option) {
                            Image(systemName: iconName)
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(label(option))
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .fixedSize()
                    }
                    .foregroundStyle(selected ? DS.inkPrimary : DS.inkSecondary)
                    .padding(.horizontal, 11)
                    .frame(height: 24)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(DS.surfaceElevated)
                                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(DS.hairline, lineWidth: 0.75)
                                )
                                .matchedGeometryEffect(id: "pill-selection", in: pillNS)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(DS.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .fixedSize()
    }
}

/// 克制精致的小徽标胶囊
struct SubtleBadge: View {
    let text: String
    var color: Color = DS.inkSecondary
    var filled: Bool = true

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(filled ? color.opacity(0.11) : Color.clear))
            .overlay(Capsule().strokeBorder(color.opacity(filled ? 0.16 : 0.22), lineWidth: 0.75))
            .fixedSize()
    }
}

/// 精致协议图标徽章（替代呆板大文件夹图标）
struct ServerEmblem: View {
    let scheme: WebDAVScheme
    let environment: ServerEnvironment
    var size: CGFloat = 36

    private var accent: Color {
        environment.color ?? (scheme == .https ? Color(red: 0.05, green: 0.58, blue: 0.53) : DS.accentIndigo)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.16), accent.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(accent.opacity(0.22), lineWidth: 1)

            Image(systemName: scheme == .https ? "lock.icloud.fill" : "externaldrive.connected.to.line.below.fill")
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(accent)
        }
        .frame(width: size, height: size)
    }
}
