import Foundation
import Testing
@testable import Techne

struct BackgroundWorkerTests {
    @Test
    func nonRepositoryHasNoBranchOrChanges() async {
        let session = PreviewPersistenceSession()
        let status = await BackgroundWorker.shared.getProjectStatus(path: session.persistenceRoot.directoryURL.path,
                                                                    pid: nil)
        #expect(status.branch == nil)
        #expect(status.fileCount == 0)
    }
}
