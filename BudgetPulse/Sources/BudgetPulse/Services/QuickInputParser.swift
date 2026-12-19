import Foundation

/// 快捷输入解析结果，例如：「昨天 咖啡 32 #可报销」→ 餐饮零食 / ¥32 / 备注「咖啡」/ 标签「可报销」
struct ParsedQuickInput: Equatable {
    let amount: Decimal
    let categoryName: String?
    let categoryID: UUID?
    let note: String
    let tags: [String]
    let occurredAt: Date
    let matchedKeyword: String?
}

/// 本地快速文本解析器：正则提取金额、分类、日期、标签与备注，零网络等待。
enum QuickInputParser {

    static func parse(_ raw: String, categories: [Category], now: Date = Date()) -> ParsedQuickInput? {
        var text = normalize(raw)
        guard !text.isEmpty else { return nil }

        let cal = DateHelpers.calendar

        // 1. 提取 #标签
        var tags: [String] = []
        if let tagRegex = try? NSRegularExpression(pattern: "#([^\\s#]+)") {
            let ns = text as NSString
            let matches = tagRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                if match.numberOfRanges > 1 {
                    let tag = ns.substring(with: match.range(at: 1))
                    if !tag.isEmpty { tags.insert(tag, at: 0) }
                }
            }
            text = tagRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        }

        // 2. 识别相对日期
        var occurredAt = now
        let dateTokens: [(String, Int)] = [("大前天", -3), ("前天", -2), ("昨天", -1), ("今天", 0)]
        for (token, offset) in dateTokens where text.contains(token) {
            text = text.replacingOccurrences(of: token, with: " ")
            if offset != 0, let shifted = cal.date(byAdding: .day, value: offset, to: now) {
                occurredAt = shifted
            }
            break
        }

        // 3. 提取金额：优先带货币符号/单位的数字，否则取文本中最大数字
        guard let amountMatch = extractAmount(from: &text) else { return nil }

        // 4. 匹配分类关键词（最长匹配优先）
        let activeCategories = categories.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
        var matchedCategory: Category?
        var matchedKeyword: String?
        var bestLength = 0
        for category in activeCategories {
            let keywords = Set([category.name] + Category.builtinAliases(for: category.name))
            for keyword in keywords where !keyword.isEmpty {
                guard keyword.count > bestLength else { continue }
                if let range = text.range(of: keyword, options: [.caseInsensitive]) {
                    matchedCategory = category
                    matchedKeyword = String(text[range])
                    bestLength = keyword.count
                    _ = range
                }
            }
        }
        if let matchedKeyword {
            text = text.replacingOccurrences(of: matchedKeyword, with: " ", options: [.caseInsensitive])
        }

        // 5. 清理备注
        let note = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n，,。.、:：;；-—~"))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedQuickInput(
            amount: amountMatch.rounded(2),
            categoryName: matchedCategory?.name,
            categoryID: matchedCategory?.id,
            note: String(note.prefix(60)),
            tags: tags,
            occurredAt: occurredAt,
            matchedKeyword: matchedKeyword
        )
    }

    // MARK: - Helpers

    /// 从备注文本中拆分 #标签（返回清理后的备注与标签数组）
    static func extractTags(from text: String) -> (note: String, tags: [String]) {
        var tags: [String] = []
        var cleaned = text
        if let regex = try? NSRegularExpression(pattern: "#([^\\s#]+)") {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches where match.numberOfRanges > 1 {
                let tag = ns.substring(with: match.range(at: 1))
                if !tag.isEmpty { tags.append(tag) }
            }
            cleaned = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        }
        cleaned = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, tags)
    }

    private static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 全角数字 / 小数点 / 符号 → 半角
        let fullWidth = "０１２３４５６７８９．＋－　"
        let halfWidth = Array("0123456789.+- ")
        var mapped = ""
        for ch in text {
            if let idx = fullWidth.firstIndex(of: ch) {
                mapped.append(halfWidth[fullWidth.distance(from: fullWidth.startIndex, to: idx)])
            } else {
                mapped.append(ch)
            }
        }
        text = mapped
        return text
    }

    private static func extractAmount(from text: inout String) -> Decimal? {
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        // 带货币符号 / 单位
        let anchoredPatterns = [
            "(?:¥|￥|RMB|rmb)\\s*(\\d+(?:\\.\\d{1,2})?)",
            "(\\d+(?:\\.\\d{1,2})?)\\s*(?:元|块|块钱|RMB|rmb)"
        ]
        for pattern in anchoredPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            if let match = regex.firstMatch(in: text, range: fullRange), match.numberOfRanges > 1 {
                let numberRange = match.range(at: 1)
                if let value = Decimal(string: ns.substring(with: numberRange), locale: Locale(identifier: "en_US_POSIX")) {
                    let wholeRange = match.range
                    text = (text as NSString).replacingCharacters(in: wholeRange, with: " ")
                    return value > 0 ? value : nil
                }
            }
        }

        // 普通数字：取数值最大的一个（并列取靠后的）
        guard let regex = try? NSRegularExpression(pattern: "\\d+(?:\\.\\d{1,2})?") else { return nil }
        let matches = regex.matches(in: text, range: fullRange)
        var best: (value: Decimal, range: NSRange)?
        for match in matches {
            let str = ns.substring(with: match.range)
            guard let value = Decimal(string: str, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { continue }
            if let current = best {
                if value >= current.value { best = (value, match.range) }
            } else {
                best = (value, match.range)
            }
        }
        guard let best else { return nil }
        text = ns.replacingCharacters(in: best.range, with: " ")
        return best.value
    }
}
