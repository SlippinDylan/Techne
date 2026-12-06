import Foundation
import Testing
@testable import Techne

struct ProcessUtilsTests {
    @Test
    func runAndCaptureCollectsStandardOutputAndStandardError() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "printf 'out'; printf 'err' 1>&2; exit 3"]

        let result = try await ProcessUtils.runAndCapture(process)

        #expect(result.terminationStatus == 3)
        #expect(String(data: result.standardOutput, encoding: .utf8) == "out")
        #expect(String(data: result.standardError, encoding: .utf8) == "err")
    }

    @Test
    func runAndCaptureDrainsOutputLargerThanPipeCapacity() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "head -c 131072 /dev/zero; head -c 131072 /dev/zero 1>&2"
        ]

        let result = try await ProcessUtils.runAndCapture(process)

        #expect(result.terminationStatus == 0)
        #expect(result.standardOutput.count == 131_072)
        #expect(result.standardError.count == 131_072)
    }

    @Test
    func runAndWaitForTerminationReturnsProcessExitStatus() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exit 7"]

        let status = try await ProcessUtils.runAndWaitForTermination(process)

        #expect(status == 7)
    }

    @Test
    func runAndWaitForTerminationThrowsWhenProcessCannotLaunch() async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/path/that/does/not/exist")

        do {
            _ = try await ProcessUtils.runAndWaitForTermination(process)
            Issue.record("expected runAndWaitForTermination to throw launch error")
        } catch {
            #expect(true)
        }
    }
}
