import Foundation
import Testing
@testable import Techne

@MainActor
struct ADBDeployViewModelTests {
    @Test
    func cancellingPollingStopsActiveGetpropAndSkipsRemainingDevices() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let adb = root.appending(path: "adb")
        try #"""
        #!/bin/sh
        if [ "$1" = devices ]; then printf 'first\tdevice\nsecond\tdevice\n'; exit 0; fi
        echo "$2" >> "$STATE/calls"
        echo $$ > "$STATE/client.pid"
        exec /bin/sleep 10
        """#.write(to: adb, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb.path)
        let model = ADBDeployViewModel(environment: ["PATH": root.path, "STATE": root.path], log: .init(initialLogs: []))
        let task = Task { await model.updateDeviceInfo() }
        let pidFile = root.appending(path: "client.pid")
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !FileManager.default.fileExists(atPath: pidFile.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let pid = try #require(Int32(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        let cancelled = ContinuousClock.now
        task.cancel()
        await task.value
        while kill(pid, 0) == 0, cancelled.duration(to: .now) < .seconds(2) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(cancelled.duration(to: .now) < .seconds(3))
        #expect(kill(pid, 0) != 0 && errno == ESRCH)
        #expect(try String(contentsOf: root.appending(path: "calls"), encoding: .utf8) == "first\n")
        #expect(model.devices.isEmpty && model.deviceError == nil)
    }

    @Test
    func selectsDeviceRetriesAndKeepsEachArgumentIntact() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let apk = root.appending(path: "a $(ignored) \"file\".apk")
        try Data().write(to: apk)
        func tool(_ name: String, script: String) throws {
            let file = root.appending(path: name)
            try ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try tool("aapt2", script: #"""
        [ "$1" = dump ] && [ "$2" = packagename ] && [ "$3" = "$TEST_APK" ] || exit 1
        echo com.example_with.underscores
        """#)
        try tool("adb", script: #"""
        if [ "$1" = devices ]; then
          printf 'List of devices attached\nfirst\tdevice\n'
          [ ! -f "$STATE/multiple" ] || printf 'second\tdevice\n'
          exit 0
        fi
        [ "$1" = -s ] || exit 2
        shift 2
        case "$1 $2" in
          "shell getprop") echo '[ro.product.model]: [Test]' ;;
          "shell dumpsys") [ ! -f "$STATE/installed" ] || echo "lastUpdateTime=2026-01-01" ;;
          "install -r")
            [ "$3" = -d ] && [ "$4" = -t ] && [ "$5" = "$TEST_APK" ] && [ "$#" = 5 ] || exit 3
            echo Success
            [ ! -f "$STATE/fail" ] || exit 1
            [ -f "$STATE/no-evidence" ] || /usr/bin/touch "$STATE/installed" ;;
          "shell pm")
            [ -f "$STATE/installed" ] || exit 0
            if [ "$3" = list ]; then echo package:com.example_with.underscores; else echo package:/data/app/base.apk; fi ;;
          "uninstall com.example_with.underscores") /usr/bin/touch "$STATE/erased"; echo Success ;;
          "shell monkey") echo 'Events injected: 1' ;;
          *) exit 5 ;;
        esac
        """#)
        let model = ADBDeployViewModel(environment: ["PATH": root.path, "TEST_APK": apk.path, "STATE": root.path], log: LogService(initialLogs: []))
        #expect(model.devices.isEmpty)
        try Data().write(to: root.appending(path: "multiple"))
        await model.updateDeviceInfo()
        #expect(model.devices.count == 2 && model.selectedSerial == nil)
        model.selectedSerial = "second"
        model.selectAPKFile(at: apk)
        try Data().write(to: root.appending(path: "fail"))
        await model.deploy()
        guard case .failure = model.status else { Issue.record("A nonzero exit must fail"); return }
        try FileManager.default.removeItem(at: root.appending(path: "fail"))
        try Data().write(to: root.appending(path: "no-evidence"))
        await model.deploy()
        guard case .failure = model.status else { Issue.record("Install evidence is required"); return }
        model.selectAPKFile(at: root.appending(path: "wrong.txt"))
        #expect(model.selectedAPK == nil && model.apkSelectionError != nil)
        let another = root.appending(path: "another.apk")
        model.selectAPKFile(at: another)
        #expect(model.selectedAPK == nil && model.apkSelectionError != nil)
        try Data().write(to: another)
        model.selectAPKFile(at: another)
        #expect(model.selectedAPK?.url == another && model.apkSelectionError == nil)
        #expect(model.status == .idle)
        model.selectAPKFile(at: apk)
        try FileManager.default.removeItem(at: root.appending(path: "no-evidence"))
        await model.deploy()
        #expect(model.status == .success)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "erased").path))
        await model.deploy(clearingData: true)
        #expect(model.status == .success)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "erased").path))
        try FileManager.default.removeItem(at: root.appending(path: "multiple"))
        await model.updateDeviceInfo()
        #expect(model.selectedSerial == "first")
    }

    @Test
    func findToolFallsBackToLoginShellEnvironmentWhenGUIEnvironmentLacksSDK() async throws {
        let session = PreviewPersistenceSession()
        let sdk = session.persistenceRoot.directoryURL.appending(path: "custom-sdk")
        let platformTools = sdk.appending(path: "platform-tools")
        let buildTools = sdk.appending(path: "build-tools/35.0.0")
        try FileManager.default.createDirectory(at: platformTools, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: buildTools, withIntermediateDirectories: true)
        let adb = platformTools.appending(path: "adb")
        let aapt2 = buildTools.appending(path: "aapt2")
        try "#!/bin/sh\nexit 0\n".write(to: adb, atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0\n".write(to: aapt2, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: aapt2.path)

        let model = ADBDeployViewModel(
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"],
            log: LogService(initialLogs: []),
            loginShellEnvironment: { ["ANDROID_HOME": sdk.path, "PATH": platformTools.path] }
        )
        #expect(await model.resolvedToolURL(named: "adb") == adb)
        #expect(await model.resolvedToolURL(named: "aapt2") == aapt2)

        let pathOnlySDK = session.persistenceRoot.directoryURL.appending(path: "path-only-bin")
        try FileManager.default.createDirectory(at: pathOnlySDK, withIntermediateDirectories: true)
        let customADB = pathOnlySDK.appending(path: "adb")
        try "#!/bin/sh\nexit 0\n".write(to: customADB, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: customADB.path)

        let pathOnlyModel = ADBDeployViewModel(
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"],
            log: LogService(initialLogs: []),
            loginShellEnvironment: { ["PATH": pathOnlySDK.path] }
        )
        #expect(await pathOnlyModel.resolvedToolURL(named: "adb") == customADB)
    }

    @Test
    func reconcilesSelectedSerialImmediatelyAfterDeployFinishesWhenTargetDisconnectsMidDeploy() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let apk = root.appending(path: "app.apk")
        try Data().write(to: apk)
        func tool(_ name: String, script: String) throws {
            let file = root.appending(path: name)
            try ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try tool("aapt2", script: "echo com.example.app")
        try tool("adb", script: #"""
        if [ "$1" = devices ]; then
          printf 'List of devices attached\n'
          [ -f "$STATE/first_disconnected" ] || printf 'first\tdevice\n'
          printf 'second\tdevice\n'
          exit 0
        fi
        [ "$1" = -s ] || exit 2
        shift 2
        case "$1 $2" in
          "shell getprop") echo '[ro.product.model]: [Test]' ;;
          "shell dumpsys") ;;
          "install -r")
            /usr/bin/touch "$STATE/installing"
            i=0
            while [ ! -f "$STATE/finish_install" ] && [ "$i" -lt 200 ]; do
              /bin/sleep 0.02
              i=$((i + 1))
            done
            exit 1 ;;
          *) exit 5 ;;
        esac
        """#)
        let model = ADBDeployViewModel(environment: ["PATH": root.path, "STATE": root.path], log: LogService(initialLogs: []))
        await model.updateDeviceInfo()
        #expect(model.devices.count == 2 && model.selectedSerial == nil)

        model.selectedSerial = "first"
        model.selectAPKFile(at: apk)

        let deployTask = Task { await model.deploy() }
        let installingMarker = root.appending(path: "installing")
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !FileManager.default.fileExists(atPath: installingMarker.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: installingMarker.path))
        #expect(model.isDeploying)

        try Data().write(to: root.appending(path: "first_disconnected"))
        await model.updateDeviceInfo()
        #expect(model.devices.map(\.serial) == ["second"])
        #expect(model.selectedSerial == "first")

        try Data().write(to: root.appending(path: "finish_install"))
        await deployTask.value
        #expect(!model.isDeploying)
        #expect(model.selectedSerial == "second")
    }
}
