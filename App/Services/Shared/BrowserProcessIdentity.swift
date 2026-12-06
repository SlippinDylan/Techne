import Darwin
import Foundation

enum BrowserProcessIdentity {
    static func usesProfile(_ path: String, pid: Int32) throws -> Bool {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0 else {
            if errno == ESRCH { return false }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0 else {
            if errno == ESRCH { return false }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        // KERN_PROCARGS2 contains argc, the executable path, padding, argv, then the environment.
        let header = MemoryLayout<Int32>.size
        guard size > header, let pathEnd = bytes[header..<size].firstIndex(of: 0),
              var start = bytes[pathEnd..<size].firstIndex(where: { $0 != 0 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let count = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let argument = "--user-data-dir=\(path)".utf8
        for index in 0..<count {
            guard let end = bytes[start..<size].firstIndex(of: 0) else { throw CocoaError(.fileReadCorruptFile) }
            if index > 0, bytes[start..<end].elementsEqual(argument) { return true }
            start = end + 1
        }
        return false
    }
}
