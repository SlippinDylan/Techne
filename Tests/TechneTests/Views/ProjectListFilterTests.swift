import Testing
@testable import Techne

struct ProjectListFilterTests {
    @Test
    func combinesSearchAcrossNameBranchAndPathWithStatus() {
        var project = Project(name: "Frontend", path: "/workspace/site", type: .devServer, currentBranch: "feature/one")
        for query in ["FRONT", "feature", " site "] {
            #expect(ProjectListFilter.all.includes(project, query: query, detected: false))
        }
        #expect(!ProjectListFilter.running.includes(project, query: "", detected: false))
        #expect(ProjectListFilter.running.includes(project, query: "site", detected: true))
        #expect(!ProjectListFilter.changed.includes(project, query: "", detected: true))
        project.uncommittedFileCount = 1
        #expect(ProjectListFilter.changed.includes(project, query: "front", detected: false))
        #expect(!ProjectListFilter.changed.includes(project, query: "other", detected: false))
    }
}
