import SwiftUI
import Combine

/// 与 `@State` 语义等价的本地状态包装器。
///
/// 说明：本工程使用命令行工具链（Command Line Tools）即可编译运行，而新版 SDK 中 SwiftUI 的 `@State`
/// 依赖 Xcode 内置的 SwiftUIMacros 编译器插件。这里基于 `StateObject + ObservableObject` 实现等价能力：
/// - 生命周期与视图身份一致（首次创建后保持不变，视图重建不会重置状态）；
/// - 支持 `$value` 投影为 `Binding<Value>`（用于 TextField、Picker、chartXSelection 等）；
/// - 支持在闭包中直接赋值（nonmutating set）。
@propertyWrapper
struct BPState<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value

        init(_ value: Value) {
            self.value = value
        }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: Box(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(
            get: { box.value },
            set: { box.value = $0 }
        )
    }
}
