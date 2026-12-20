import Foundation

@main
struct ContractSmoke {
    static func main() async throws {
        try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
        let jobs: [JobDTO] = try await APIClient.get("jobs")
        precondition(jobs.count == 1 && jobs[0].salary == "INR 30,000/month")
        var request = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
        request.name = "Swift Contract Test"
        request.graduationYear = 2028
        request.skills = ["Python"]
        request.preferences = PreferencesDTO(preferredRoles: ["Software Engineering"], preferredLocations: ["Bengaluru"])
        let profile: ProfileDTO = try await APIClient.send("profile", method: "PUT", body: request)
        precondition(profile.name == request.name && profile.preferences?.preferredRoles == ["Software Engineering"])
        let scores: RecommendationsDTO = try await APIClient.get("recommendations", query: APIClient.deviceQuery())
        precondition(scores.results.first?.jobId == jobs[0].id)
        let mark: JobMarkDTO = try await APIClient.send("jobs/\(jobs[0].id)/mark", method: "PUT", body: JobMarkRequest(deviceId: DeviceIdentity.deviceID, liked: true, applied: true))
        precondition(mark.liked && mark.applied && mark.appliedAt != nil)
        let post: DiscussionDTO = try await APIClient.send("community/discussions", method: "POST", body: CreateDiscussionRequest(deviceId: DeviceIdentity.deviceID, category: "General Discussion", company: nil, title: "Swift client", body: "A local contract test", topics: []))
        let comment: CommentDTO = try await APIClient.send("community/discussions/\(post.id)/comments", method: "POST", body: CreateCommentRequest(deviceId: DeviceIdentity.deviceID, body: "Comment", parentId: nil))
        let detail: DiscussionDetailDTO = try await APIClient.get("community/discussions/\(post.id)", query: APIClient.deviceQuery())
        precondition(detail.comments.first?.id == comment.id && detail.isMine)
        let question: InterviewQuestionDTO = try await APIClient.send("interview/questions", method: "POST", body: CreateQuestionRequest(deviceId: DeviceIdentity.deviceID, question: "How does a hash map work?", topic: "Array & DSA", company: nil, role: nil, difficulty: "General", hint: nil, approach: nil, answer: nil))
        let saved: SavedResponse = try await APIClient.post("interview/questions/\(question.id)/save", query: APIClient.deviceQuery())
        precondition(saved.saved)
        let raw = """
        {"id":"swift-resume","title":"Swift Resume","file_name":"Resume.pdf","upload_date":"Just now","last_modified_date":"Just now","file_size":"","is_default":true,"template":"Standard","card_color_index":0,"optimization_count":0,"summary":"Python engineer","experiences":[],"projects":[],"skills":["Python"],"education":[],"achievements":[]}
        """
        let record = try APIClient.decoder.decode(ResumeRecord.self, from: Data(raw.utf8))
        let _: StoredResumeDTO = try await APIClient.send("resumes/swift-resume", method: "PUT", body: SaveResumeRequest(deviceId: DeviceIdentity.deviceID, data: record))
        let resumes: [StoredResumeDTO] = try await APIClient.get("resumes", query: APIClient.deviceQuery())
        precondition(resumes.first?.data.summary == "Python engineer")
        try await APIClient.delete("profile", query: APIClient.deviceQuery())
        let deleted: [StoredResumeDTO] = try await APIClient.get("resumes", query: APIClient.deviceQuery())
        precondition(deleted.isEmpty)
        print("PASS: Swift URLSession → local FastAPI → SQLite: jobs, profile/preferences, recommendations, marks, discussion/comment/detail, interview save, resume round trip, account deletion")
        }
    }
}
