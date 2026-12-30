import SwiftUI

/// 环境标签（测试 / 预发 / 正式；未设置环境时不显示）
struct EnvironmentTag: View {
    @Environment(\.backgroundProminence) private var backgroundProminence

    let environment: ServerEnvironment
    /// 实底白字，用于正式环境的窗口标题
    var isProminent: Bool = false

    var body: some View {
        if let color = environment.color {
            // 选中行是强调色底，改用白字保证可读
            let isOnAccent = backgroundProminence == .increased
            Text(environment.shortLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isProminent || isOnAccent ? .white : color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(
                    isOnAccent ? .white.opacity(0.22) : color.opacity(isProminent ? 1 : 0.13),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .fixedSize()
                .accessibilityLabel("\(environment.shortLabel)环境")
        }
    }
}

extension String {
    /// 工具栏按内容占宽，过长的名称在这里截断中间部分；按实际显示宽度计算，中文和字母都准确
    func middleTruncated(toWidth maxWidth: CGFloat, style: NSFont.TextStyle) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.preferredFont(forTextStyle: style)]
        func fits(_ text: String) -> Bool {
            (text as NSString).size(withAttributes: attributes).width <= maxWidth
        }
        if fits(self) { return self }
        var kept = count - 1
        while kept > 2 {
            let candidate = "\(prefix((kept + 1) / 2))…\(suffix(kept / 2))"
            if fits(candidate) { return candidate }
            kept -= 1
        }
        return "\(prefix(1))…"
    }
}

/// 工具栏主按钮：浅色模式用强调色；深色模式大块亮蓝过于刺眼，与相邻按钮一样用中性灰
private struct ProminentToolbarStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let tint = colorScheme == .dark ? Color(white: 0.32) : nil
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glassProminent).tint(tint)
        } else {
            content.buttonStyle(.borderedProminent).tint(tint)
        }
    }
}

// MARK: - macOS 26 玻璃样式，旧系统使用对应的标准样式

extension ToolbarContent {
    /// 标题、搜索框这类非按钮内容不加玻璃底
    @ToolbarContentBuilder
    func hidingGlassBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

extension View {
    /// 窗口标题由工具栏内容代替；不移除时，空标题仍会占位并把按钮挤进溢出菜单
    @ViewBuilder
    func removingToolbarTitle() -> some View {
        if #available(macOS 26.0, *) {
            toolbar(removing: .title)
        } else {
            self
        }
    }

    /// 去掉工具栏下方的横线
    @ViewBuilder
    func removingToolbarSeparator() -> some View {
        if #available(macOS 15.0, *) {
            toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            self
        }
    }

    /// 工具栏主按钮
    @ViewBuilder
    func prominentToolbarStyle() -> some View {
        modifier(ProminentToolbarStyle())
    }

    /// 浮在内容上的卡片
    @ViewBuilder
    func floatingCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.separator))
        }
    }
}
