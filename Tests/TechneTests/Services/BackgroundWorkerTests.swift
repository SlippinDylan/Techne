import Foundation
import Testing
@testable import Techne

struct BackgroundWorkerTests {
    @Test(arguments: ["", "packages/app"])
    func monitorUsesTheGitIndexAndIgnoreRulesForRootArtifacts(subdirectory: String) async throws {
        let session = PreviewPersistenceSession()
        let repo = session.persistenceRoot.directoryURL
        let project = subdirectory.isEmpty ? repo : repo.appending(path: subdirectory)
        let build = project.appending(path: "build")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let tracked = build.appending(path: "webpack.config.js")
        let artifact = build.appending(path: "bundle.js")
        try Data().write(to: tracked)
        try Data().write(to: artifact)
        try Data("build/\ntarget/\n".utf8).write(to: repo.appending(path: ".gitignore"))
        for (directory, args) in [(repo, ["init", "-q"]), (project, ["add", "-f", "build/webpack.config.js"])] {
            let git = Process()
            git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            git.arguments = ["-C", directory.path] + args
            try #require(try await ProcessUtils.runAndCapture(git).terminationStatus == 0)
        }
        func notifies(_ paths: [String]) -> Bool {
            GitWorkspaceMonitor.shouldNotify(paths: paths.map { project.appending(path: $0).path }, root: project.path)
        }
        try Data("changed".utf8).write(to: tracked)
        #expect(notifies(["build/webpack.config.js"]))
        #expect(notifies(["build"]))
        #expect(notifies(["build/bundle.js", "build/webpack.config.js"]))
        #expect(!notifies(["build/bundle.js", "target/object"]))
        try FileManager.default.removeItem(at: tracked)
        #expect(GitWorkspaceMonitor.shouldNotify(path: tracked.path, root: project.path))
        for name in ["dist/new.js", "src/target/model.ts", "src/build/index.js", "src/dist/source.ts", ".git/HEAD", ".git/index"] {
            #expect(notifies([name]))
        }
        #expect(!notifies(["packages/ui/node_modules/pkg/index.js", ".git/logs/HEAD"]))
    }

    @Test
    func nonRepositoryHasNoBranchOrChanges() async {
        let session = PreviewPersistenceSession()
        let status = await BackgroundWorker.shared.getProjectStatus(path: session.persistenceRoot.directoryURL.path,
                                                                    pid: nil)
        #expect(status.branch == nil)
        #expect(status.fileCount == 0)
    }
}
