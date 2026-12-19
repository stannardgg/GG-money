import SwiftUI
import AppKit

// MARK: - 颜色扩展

extension Color {
    /// 十六进制颜色，如 "#FF9500"
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        switch cleaned.count {
        case 3:
            r = Double((value >> 8) & 0xF) / 15
            g = Double((value >> 4) & 0xF) / 15
            b = Double(value & 0xF) / 15
            a = 1
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        case 8:
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        default:
            r = 0.5; g = 0.5; b = 0.5; a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// 自适应深浅色
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua])
            return match == .darkAqua ? dark : light
        })
    }
}

extension NSColor {
    convenience init(hexString: String, alpha: CGFloat = 1) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xFF) / 255
        let g = CGFloat((value >> 8) & 0xFF) / 255
        let b = CGFloat(value & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

// MARK: - 主题

enum Theme {
    // 品牌色取自应用图标：墨绿底、翡翠环、金币
    static let brand = Color(hex: "#12A67F")
    static let brandDeep = Color(hex: "#0B4F45")
    static let brandBright = Color(hex: "#2FD3A5")
    static let gold = Color(hex: "#E0A93B")
    static let goldLight = Color(hex: "#F2C766")
    static let danger = Color(hex: "#E0484D")
    static let warning = Color(hex: "#E5A00D")

    static let pageBackground = Color(light: NSColor(hexString: "#F2F5F3"), dark: NSColor(hexString: "#0D1312"))
    static let cardBackground = Color(light: NSColor(hexString: "#FFFFFF"), dark: NSColor(hexString: "#17201F"))
    static let cardBackgroundElevated = Color(light: NSColor(hexString: "#F7FAF8"), dark: NSColor(hexString: "#1D2827"))
    static let stroke = Color(light: NSColor(hexString: "#E1E8E4"), dark: NSColor(hexString: "#283533"))
    static let subtleFill = Color(light: NSColor(hexString: "#EEF3F0"), dark: NSColor(hexString: "#222D2B"))

    static let brandGradient = LinearGradient(
        colors: [Color(hex: "#19B98D"), Color(hex: "#0C7A63")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let goldGradient = LinearGradient(
        colors: [Color(hex: "#F5D078"), Color(hex: "#D99A2B")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroGradient = LinearGradient(
        colors: [Color(hex: "#0E3B35"), Color(hex: "#0B2422")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - 通用卡片修饰

struct CardStyle: ViewModifier {
    var padding: CGFloat = 18
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 4)
    }
}

extension View {
    func cardStyle(padding: CGFloat = 18, cornerRadius: CGFloat = 18) -> some View {
        modifier(CardStyle(padding: padding, cornerRadius: cornerRadius))
    }
}

// MARK: - 小组件

/// 圆角进度条
struct ProgressBarView: View {
    var value: Double            // 0...1
    var color: Color
    var height: CGFloat = 8
    var trackColor: Color = Theme.subtleFill

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(trackColor)
                Capsule()
                    .fill(color)
                    .frame(width: max(0, min(1, value)) * geo.size.width)
                    .animation(.easeInOut(duration: 0.35), value: value)
            }
        }
        .frame(height: height)
    }
}

/// 小标签胶囊
struct PillTag: View {
    let text: String
    var color: Color = Theme.brand

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.13)))
    }
}

/// 分类图标圆角徽章
struct CategoryIconBadge: View {
    let symbolName: String
    let colorHex: String
    var size: CGFloat = 36

    var body: some View {
        let color = Color(hex: colorHex)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(color.opacity(0.16))
            Image(systemName: symbolName)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
    }
}

/// 页面标题区
struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}

/// 卡片标题
struct CardTitle: View {
    let title: String
    var subtitle: String? = nil
    var symbolName: String? = nil
    var tint: Color = Theme.brand

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 主按钮样式
struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.brand
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color)
                    .opacity(configuration.isPressed ? 0.8 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 次按钮样式
struct SecondaryButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 14
    var verticalPadding: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.subtleFill.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 图标按钮（圆形悬停按钮）
struct IconActionButton: View {
    let symbolName: String
    var tint: Color = .secondary
    var help: String = ""
    let action: () -> Void
    @BPState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(Circle().fill(hovering ? Theme.subtleFill : Color.clear))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

/// 空状态占位
struct EmptyStateView: View {
    let symbolName: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbolName)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Theme.brand.opacity(0.7))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

/// 状态颜色
extension BudgetStatus {
    /// 菜单栏专用颜色（在浅色 / 深色菜单栏上都清晰可读）
    var menuBarColor: NSColor {
        switch self {
        case .healthy: return NSColor(hexString: "#22A06B")
        case .warning: return NSColor(hexString: "#D9920B")
        case .danger, .over: return NSColor(hexString: "#D64545")
        case .unset: return NSColor(hexString: "#8E8E93")
        }
    }
}
