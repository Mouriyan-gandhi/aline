import Foundation

@main
struct ResumeUploadSmoke {
    @MainActor
    static func main() async throws {
        guard let path = ProcessInfo.processInfo.environment["ALINE_TEST_RESUME"] else {
            fatalError("Set ALINE_TEST_RESUME to a local PDF fixture")
        }
        let url = URL(fileURLWithPath: path)
        let prepared = try ResumeSource.prepare(url)
        precondition(prepared.contentType == "application/pdf" && !prepared.text.isEmpty)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let invalid = tmp.appendingPathComponent("invalid.pdf")
        try Data("not a pdf".utf8).write(to: invalid)
        do { _ = try ResumeSource.prepare(invalid); fatalError("Invalid PDF accepted") }
        catch ResumeSource.ImportError.invalidPDF { }
        let identity = UUID().uuidString
        try await DeviceIdentity.identityContext.withValue(identity) {
            let vm = ResumeViewModel()
            let saved = await vm.importBackendResume(prepared).value
            precondition(saved && vm.resumes.count == 1)
            let document = vm.resumes[0]
            precondition(document.fileName == url.lastPathComponent && document.sourceContentType == "application/pdf")
            precondition(document.sourceText == prepared.text && document.analysisVersion == ResumeAnalysis.version)
            // Metadata reload and master-status edits must keep the original intact.
            await vm.loadBackend()
            precondition(vm.resumes.first?.sourceContentType == "application/pdf")
            var updated = vm.resumes[0]
            updated.isDefault = true
            try await AlineAPI.saveResume(updated)
            let downloaded = try await ResumeSource.download(updated)
            defer { ResumeSource.removePreview(downloaded) }
            let bytes = try Data(contentsOf: downloaded)
            precondition(bytes == prepared.data)
            try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
                do { _ = try await ResumeSource.download(updated); fatalError("Other identity accessed resume") }
                catch APIError.badStatus(404) { }
            }
            try await AlineAPI.deleteResume(document.id)
            do { _ = try await ResumeSource.download(document); fatalError("Deleted resume bytes survived") }
            catch APIError.badStatus(404) { }
        }
        print("Resume upload smoke passed: real PDF read, upload, reload, exact byte download, identity isolation and deletion.")
    }
}
