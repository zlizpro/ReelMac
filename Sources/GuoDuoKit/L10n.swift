import Foundation

/// 运行时字符串本地化：主应用 Resources/<lang>.lproj/Localizable.strings 提供
/// 简体中文键 → English / 繁體中文。用于 String 变量传入的标签（SwiftUI 字面量
/// Text("…") 会自动本地化，但 helper 参数、enum rawValue 等需要显式走这里）。
public enum L10n {
    public static func t(_ key: String) -> String {
        guard !key.isEmpty else { return key }
        return Bundle.main.localizedString(forKey: key, value: key, table: "Localizable")
    }

    /// 动态文案：key 用 %d / %@ 占位；翻译缺失时回退到格式化后的中文原文。
    public static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }
}
