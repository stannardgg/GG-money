import AppKit
import SwiftUI

/// 品牌图标资源：应用图标来自 Resources/AppIcon.jpg（由设计稿 JPG 转换）。
@MainActor
enum BrandAssets {
    static let icon: NSImage = {
        let candidates: [URL?] = [
            Bundle.module.url(forResource: "AppIcon", withExtension: "jpg"),
            Bundle.module.url(forResource: "AppIcon", withExtension: "jpg", subdirectory: "Resources")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return NSApp?.applicationIconImage ?? NSImage(size: NSSize(width: 256, height: 256))
    }()

    /// 菜单栏 / 行内使用的小尺寸圆角图标
    static let smallIcon: NSImage = roundedIcon(size: 18, radius: 4.5)
    static let cornerIcon: NSImage = roundedIcon(size: 64, radius: 15)
    static let largeIcon: NSImage = roundedIcon(size: 128, radius: 28)

    private static func roundedIcon(size: CGFloat, radius: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            path.addClip()
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// 菜单栏状态项渲染：应用图标 + 动态剩余预算文本（按预算状态变色：绿 / 琥珀 / 红）。
@MainActor
enum MenuBarLabelRenderer {
    static func makeImage(mode: MenuBarDisplayMode, summary: BudgetSummary) -> NSImage {
        let icon = BrandAssets.smallIcon
        let color = summary.status.menuBarColor

        if mode == .iconOnly {
            let height: CGFloat = 20
            let image = NSImage(size: NSSize(width: height, height: height), flipped: false) { rect in
                let iconRect = NSRect(x: 0, y: (rect.height - 18) / 2, width: 18, height: 18)
                icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                // 右下角状态圆点
                let dotSize: CGFloat = 7
                let dotRect = NSRect(x: rect.maxX - dotSize, y: 1, width: dotSize, height: dotSize)
                let dotPath = NSBezierPath(ovalIn: dotRect)
                color.setFill()
                dotPath.fill()
                return true
            }
            image.isTemplate = false
            return image
        }

        let text: String
        switch mode {
        case .remaining:
            text = Formatters.currencyCompact(summary.remaining)
        case .percent:
            if summary.totalLimit > 0 {
                let remainPercent = Int((max(summary.remainingRatio, 0) * 100).rounded())
                text = summary.remaining < 0 ? "超支" : "剩 \(remainPercent)%"
            } else {
                text = "未设预算"
            }
        case .iconOnly:
            text = ""
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let textSize = attributed.size()

        let iconSize: CGFloat = 18
        let spacing: CGFloat = 4
        let totalWidth = ceil(iconSize + spacing + textSize.width)
        let totalHeight: CGFloat = 22

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { rect in
            let iconRect = NSRect(x: 0, y: (rect.height - iconSize) / 2, width: iconSize, height: iconSize)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            attributed.draw(at: NSPoint(x: iconSize + spacing, y: (rect.height - textSize.height) / 2))
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// NSVisualEffectView 包装，用于悬浮窗毛玻璃背景
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.wantsLayer = true
        if cornerRadius > 0 {
            view.layer?.cornerRadius = cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        }
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}
