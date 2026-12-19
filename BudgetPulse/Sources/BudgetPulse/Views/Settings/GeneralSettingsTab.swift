import SwiftUI

/// 通用与快捷键：菜单栏显示模式与预览、全局快捷键录制、预算预警规则、iCloud 同步开关、关于。
struct GeneralSettingsTab: View {
    @Environment(AppModel.self) private var model

    @AppStorage(AppStorageKeys.menuBarDisplayMode) private var displayModeRaw: String = MenuBarDisplayMode.remaining.rawValue
    @AppStorage(AppStorageKeys.cloudSyncEnabled) private var cloudSyncEnabled = false

    var body: some View {
        let mode = MenuBarDisplayMode(rawValue: displayModeRaw) ?? .remaining
        let now = model.now
        let summary = BudgetService.summary(
            monthKey: DateHelpers.monthKey(for: now),
            budgets: model.allBudgets,
            expenses: model.allExpensesSorted,
            categories: [],
            now: now
        )
        VStack(alignment: .leading, spacing: 16) {
            menuBarCard(mode: mode, summary: summary)
            hotkeyCard
            warningRulesCard
            cloudCard
            aboutCard
        }
    }

    // MARK: - 菜单栏显示

    private func menuBarCard(mode: MenuBarDisplayMode, summary: BudgetSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "菜单栏常驻显示", subtitle: "实时剩余预算的展示方式", symbolName: "menubar.rectangle", tint: Theme.brand)

            HStack {
                Spacer()
                VStack(spacing: 6) {
                    HStack(spacing: 18) {
                        Image(nsImage: MenuBarLabelRenderer.makeImage(mode: mode, summary: summary))
                        HStack(spacing: 10) {
                            Image(systemName: "wifi").font(.system(size: 11, weight: .medium))
                            Image(systemName: "battery.75").font(.system(size: 11, weight: .medium))
                            Text("12月16日 周三 09:41").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(hex: "#1C2423")))
                    Text("菜单栏效果预览（随剩余预算状态自动变色）")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }

            VStack(spacing: 6) {
                ForEach(MenuBarDisplayMode.allCases) { item in
                    let selected = mode == item
                    Button {
                        displayModeRaw = item.rawValue
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 13))
                                .foregroundStyle(selected ? Theme.brand : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(item.description)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selected ? Theme.brand.opacity(0.09) : Theme.subtleFill.opacity(0.5))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .cardStyle()
    }

    // MARK: - 全局快捷键

    private var hotkeyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "全局快捷键", subtitle: "任意应用（含全屏）下随时呼出悬浮记账窗", symbolName: "keyboard.fill", tint: Color(hex: "#BF5AF2"))

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("呼出快速记账悬浮窗")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Spotlight 风格输入条：输入「咖啡 32」→ 回车即记，ESC 关闭；支持「昨天」「#标签」等自然语言解析。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HotkeyRecorderView()
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.subtleFill.opacity(0.6)))

            HStack(spacing: 8) {
                Text("默认快捷键为 ⌘⇧E。点击右侧录制框后按下新的组合键即可修改；按 Delete 键可清除。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    FloatingPanelController.shared.show()
                } label: {
                    Label("立即测试悬浮窗", systemImage: "rectangle.inset.filled.and.person.filled")
                }
                .buttonStyle(SecondaryButtonStyle(horizontalPadding: 11, verticalPadding: 6))
            }
        }
        .cardStyle()
    }

    // MARK: - 预警规则

    private var warningRulesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "预算预警规则", subtitle: "菜单栏、弹窗与卡片中的状态颜色", symbolName: "exclamationmark.triangle.fill", tint: Theme.gold)

            VStack(spacing: 8) {
                ruleRow(color: BudgetStatus.healthy.color, range: "剩余 > 30%", label: "预算健康 · 绿色")
                ruleRow(color: BudgetStatus.warning.color, range: "剩余 10% ~ 30%", label: "注意节奏 · 琥珀色")
                ruleRow(color: BudgetStatus.danger.color, range: "剩余 < 10%", label: "临近上限 · 橙红色")
                ruleRow(color: BudgetStatus.over.color, range: "已超支", label: "显示为负数（如 -¥120.00）· 红色")
            }

            Text("每月预算按起始日（当前为每月 \(model.monthStartDay) 号）独立计算；跨周期自动切换并沿用上月月度预算，不结转余额。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private func ruleRow(color: Color, range: String, label: String) -> some View {
        HStack(spacing: 9) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(range)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 132, alignment: .leading)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.subtleFill.opacity(0.5)))
    }

    // MARK: - iCloud 同步

    private var cloudCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: "iCloud 同步（CloudKit · 预留）", subtitle: "实验性 Apple 生态同步，与 Web / iPhone 账号云同步相互独立", symbolName: "icloud.fill", tint: Color(hex: "#0A84FF"))

            Toggle(isOn: $cloudSyncEnabled) {
                Text("启用 iCloud 私有数据库同步（重启应用后生效）")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Text("与 Web 版 / iPhone 共用账号并同步账本请使用「数据与扩展 → 账号云同步（Web 端 / iPhone）」，该通道无需 iCloud 权限。本开关为 Apple 生态内的预留能力：数据模型已遵循 CloudKit 约束（无唯一约束、金额 Decimal、关系可选），开启后需应用具备 iCloud / CloudKit 权限与容器 \(ModelContainerFactory.cloudContainerID)（示例打包脚本默认 ad-hoc 签名不含该权限，会自动回退本地 SQLite，详见 README）。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Circle()
                    .fill(cloudSyncEnabled ? (ModelContainerFactory.hasCloudKitEntitlement ? Theme.gold : .secondary) : Theme.brand)
                    .frame(width: 7, height: 7)
                Text(
                    cloudSyncEnabled
                        ? (ModelContainerFactory.hasCloudKitEntitlement
                            ? "下一轮启动将尝试连接 CloudKit 私有数据库，失败时自动回退本地存储"
                            : "已开启开关，但当前 Ad-hoc 签名无 iCloud 权限，已自动安全回退本地 SQLite")
                        : "当前使用本地 SQLite（Local-First），数据保存在本机应用支持目录"
                )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    // MARK: - 关于

    private var aboutCard: some View {
        HStack(spacing: 14) {
            Image(nsImage: BrandAssets.largeIcon)
                .resizable()
                .frame(width: 62, height: 62)
                .shadow(color: Theme.brand.opacity(0.2), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text("BudgetPulse 1.0.0")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text("本地优先的 macOS「本月额外开支」与「实时剩余预算」管理工具")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text("Swift 6 · SwiftUI · Core Data · Swift Charts · Keychain · Carbon Hotkey")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .cardStyle()
    }
}
