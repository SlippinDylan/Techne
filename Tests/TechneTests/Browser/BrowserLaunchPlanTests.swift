import Foundation
import Testing
@testable import Techne

struct BrowserLaunchPlanTests {
    @Test
    func chromiumPlanOmitsURLWhenLaunchingStandaloneInstance() throws {
        let browser = Browser(
            type: .chrome,
            appURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
            isDefault: false
        )
        let request = BrowserLaunchRequest.devServer(
            browser: browser,
            port: 4173,
            projectPath: "/Users/test/project",
            shouldOpenURL: false,
            launchSource: "discovered-server"
        )

        let profileDirectoryURL = URL(fileURLWithPath: "/tmp/techne-tests/profile-1")
        let plan = try BrowserLaunchPlan(
            request: request,
            profileDirectoryURL: profileDirectoryURL,
            resolvedDebugPort: 9333
        )

        #expect(plan.applicationURL == browser.appURL)
        #expect(plan.arguments.contains("--user-data-dir=\(profileDirectoryURL.path)"))
        #expect(plan.arguments.contains("--remote-debugging-port=9333"))
        #expect(plan.arguments.contains("--no-first-run"))
        #expect(plan.arguments.contains("--no-default-browser-check"))
        #expect(plan.arguments.contains("http://localhost:4173") == false)
        #expect(plan.urlsToOpen.isEmpty)
        #expect(plan.createsNewApplicationInstance)
        #expect(plan.activates)
    }

    @Test
    func safariPlanUsesURLPayloadWithoutChromiumFlags() throws {
        let browser = Browser(
            type: .safari,
            appURL: URL(fileURLWithPath: "/Applications/Safari.app"),
            isDefault: false
        )
        let request = BrowserLaunchRequest.devServer(
            browser: browser,
            port: 3000,
            projectPath: "/Users/test/project",
            shouldOpenURL: true,
            launchSource: "project-card"
        )

        let plan = try BrowserLaunchPlan(
            request: request,
            profileDirectoryURL: nil,
            resolvedDebugPort: nil
        )

        #expect(plan.applicationURL == browser.appURL)
        #expect(plan.arguments.isEmpty)
        #expect(plan.urlsToOpen.map(\.absoluteString) == ["http://localhost:3000"])
        #expect(plan.createsNewApplicationInstance == false)
    }
}

struct BrowserPortProbeTests {
    @Test @MainActor
    func concurrentLaunchesReservePortsBeforeProbingAndHandThemToLiveRecords() async throws {
        let session = PreviewPersistenceSession()
        let store = BrowserInstanceStore(rootDirectoryURL: session.persistenceRoot.directoryURL)
        let firstProbe = AsyncStream<Void>.makeStream()
        let release = store.rootDirectoryURL.appending(path: "release")
        let base = AppConfig.Browser.defaultDebugPort
        let service = BrowserLaunchService(instanceStore: store, openApplication: { _ in getpid() },
                                           listeningPortTask: { port in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            if port == base {
                firstProbe.continuation.yield()
                task.arguments = ["-c", #"i=0; while [ ! -f "$1" ] && [ "$i" -lt 100 ]; do sleep .02; i=$((i+1)); done; exit 1"#, "probe", release.path]
            } else { task.arguments = ["-c", "exit 1"] }
            return task
        })
        let browser = Browser(type: .chrome, appURL: URL(fileURLWithPath: "/test/browser"), isDefault: false)
        func request(_ name: String) -> BrowserLaunchRequest { .manual(browser: browser, url: nil, launchSource: name) }
        let first = Task { try await service.launchBrowser(request("first")).get() }
        for await _ in firstProbe.stream { break }
        _ = try await service.launchBrowser(request("second")).get()
        #expect(try store.loadTrackedInstances().map(\.debugPort) == [base + 1])
        try Data().write(to: release)
        _ = try await first.value
        _ = try await service.launchBrowser(request("third")).get()
        #expect(try Set(store.loadTrackedInstances().compactMap(\.debugPort)) == [base, base + 1, base + 2])
    }

    @MainActor
    @Test
    func asyncProbeDistinguishesOccupiedFreeAndUnavailablePorts() async {
        let service = BrowserLaunchService(listeningPortTask: { port in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            switch port {
            case 9222: task.arguments = ["-c", "echo LISTEN"]
            case 9223: task.arguments = ["-c", "exit 1"]
            default: task.arguments = ["-c", "echo unavailable >&2; exit 1"]
            }
            return task
        })
        #expect(await service.findAvailablePort(startingFrom: 9222) == 9223)
        #expect(await service.isPortAvailable(9224) == nil)
        #expect(await service.findAvailablePort(startingFrom: 9224) == nil)
    }
}

struct BrowserLaunchServiceTests {
    @MainActor
    @Test
    func findAvailablePortReturnsStartingPortWhenItIsFree() async throws {
        let port = try Self.makeUnusedTCPPort()
        let service = BrowserLaunchService()

        #expect(await service.findAvailablePort(startingFrom: port) == port)
    }

    @MainActor
    @Test
    func isPortAvailableReturnsFalseForListeningPort() async throws {
        let listener = try TCPTestListener()
        defer { listener.close() }

        let service = BrowserLaunchService()

        #expect(await service.isPortAvailable(listener.port) == false)
    }

    private static func makeUnusedTCPPort() throws -> Int {
        let listener = try TCPTestListener()
        let port = listener.port
        listener.close()
        return port
    }
}

private final class TCPTestListener {
    let socketFD: Int32
    let port: Int
    private var isClosed = false

    init() throws {
        let socketFD = socket(AF_INET, SOCK_STREAM, 0)
        guard socketFD >= 0 else {
            throw POSIXError(.EIO)
        }

        var reuseAddress: Int32 = 1
        guard setsockopt(
            socketFD,
            SOL_SOCKET,
            SO_REUSEADDR,
            &reuseAddress,
            socklen_t(MemoryLayout.size(ofValue: reuseAddress))
        ) == 0 else {
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(socketFD)
            throw POSIXError(error)
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)
        address.sin_port = 0

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(socketFD, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        guard bindResult == 0 else {
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(socketFD)
            throw POSIXError(error)
        }

        guard listen(socketFD, 1) == 0 else {
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(socketFD)
            throw POSIXError(error)
        }

        var boundAddress = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(socketFD, sockaddrPointer, &length)
            }
        }

        guard nameResult == 0 else {
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(socketFD)
            throw POSIXError(error)
        }

        self.socketFD = socketFD
        self.port = Int(UInt16(bigEndian: boundAddress.sin_port))
    }

    func close() {
        guard isClosed == false else {
            return
        }

        isClosed = true
        Darwin.close(socketFD)
    }

    deinit {
        Darwin.close(socketFD)
    }
}
