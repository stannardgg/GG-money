import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case budget = "预算与分类"
    case general = "通用与快捷键"
    case agent = "AI 助手"
    case data = "数据与扩展"

    var id: String { rawValue }
}

/// 预算与设置页：内部分为预算与分类 / 通用与快捷键 / AI 助手 / 数据与扩展 四个分区。
struct SettingsView: View {
    @BPState private var tab: SettingsTab = .budget

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "预算与设置", subtitle: "月度预算与分类管理、菜单栏与全局快捷键、AI 模型配置、数据备份与 MCP 扩展") {
                Picker("设置分区", selection: $tab) {
                    ForEach(SettingsTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 440)
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)

            Divider().opacity(0.5)

            ScrollView {
                Group {
                    switch tab {
                    case .budget:
                        BudgetSettingsTab()
                    case .general:
                        GeneralSettingsTab()
                    case .agent:
                        AgentSettingsTab()
                    case .data:
                        DataSettingsTab()
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 20)
                .padding(.bottom, 36)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.pageBackground)
    }
}
