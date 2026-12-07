//
//  ChromeInstance.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/13.
//

import Foundation
import AppKit

struct ChromeInstance: Identifiable, Equatable {
    let record: BrowserInstanceRecord
    var id: Int32 { record.pid }
    var processName: String { record.browserName }
    var url: String { record.launchedURL }
    var debugPort: Int? { record.debugPort }

    var displayName: String {
        if url.isEmpty {
            return processName
        }
        return url
    }

    var hasDebugPort: Bool {
        debugPort != nil
    }

    func isRelated(to server: DevServer) -> Bool {
        if let launchTarget = record.launchTarget {
            return launchTarget.matches(server: server)
        }

        guard let launchedPort = launchedPort else {
            return false
        }

        return launchedPort == server.port
    }

    func belongs(to project: Project, server: DevServer?) -> Bool {
        if let path = record.launchTarget?.projectPath {
            return path == project.path
        }
        return server.map { isRelated(to: $0) } ?? false
    }

    // 获取应用图标
    var appIcon: NSImage? {
        // 从 commandLine 中提取应用路径
        // commandLine 格式类似: /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        let appPath = extractAppPath(from: record.browserAppPath)

        if !appPath.isEmpty {
            return NSWorkspace.shared.icon(forFile: appPath)
        }

        return nil
    }

    // 从命令行路径中提取 .app 路径
    private func extractAppPath(from path: String) -> String {
        guard let range = path.range(of: ".app") else { return "" }
        return String(path[..<range.upperBound])
    }

    private var launchedPort: Int? {
        if let port = URLComponents(string: url)?.port {
            return port
        }

        guard let range = url.range(of: #":(\d+)"#, options: .regularExpression) else {
            return nil
        }

        return Int(url[range].dropFirst())
    }

}
