//
//  TerminalOutputHandler.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation

/// 终端输出处理器
/// 处理进程的终端输出，包括 ANSI 码清理和输出限制
final class TerminalOutputHandler: Sendable {

    // 缓存正则表达式以提高性能
    nonisolated private static let ansiRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "\\x1B(?:[@-Z\\\\-_]|\\[[0-?]*[ -/]*[@-~])", options: [])
    }()

    /// 清理 ANSI 转义码
    nonisolated func stripANSICodes(_ text: String) -> String {
        guard let regex = Self.ansiRegex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }
}
