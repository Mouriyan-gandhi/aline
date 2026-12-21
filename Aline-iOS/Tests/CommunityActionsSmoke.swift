import Foundation
private struct CommunityScenario: Encodable {
    var delay = 0.12
    var fail = false
    var readDelay = 0.0
    var failAfterCommit = false
    var resetCounts = true
}
private struct CommunityCounts: Decodable { let writes: Int; let detailReads: Int; let maxActiveDetails: Int }
@main struct CommunityActionsSmoke {
    @MainActor private static func configure(_ s: CommunityScenario = CommunityScenario()) async throws {
        let _: EmptyResponse = try await APIClient.send("__test_community_actions", method: "POST", body: s)
    }
    @MainActor private static func counts() async throws -> CommunityCounts { try await APIClient.get("__test_community_actions") }
    @MainActor static func main() async throws {
        try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
            let vm = CommunityViewModel()
            let input = DiscussionPost(id: UUID().uuidString, type: .generalDiscussion, authorName: "You", companyName: "Test Company", timeAgo: "Just now", title: "Actions fixture", excerpt: "Fixture", fullContent: "Fixture")
            let published = await vm.publishBackend(input).value
            precondition(published)
            await vm.loadBackend()
            let id = vm.posts[0].id
            @MainActor func post() -> DiscussionPost { vm.posts.first { $0.id == id }! }
            try await configure()
            let before = post()
            let save = vm.toggleSave(for: id)
            let like = vm.toggleLike(for: id)
            precondition(post().isSaved && post().isLiked != before.isLiked)
            let s = await save.value; let l = await like.value
            precondition(s && l)
            var c = try await counts()
            precondition(c.detailReads == 0 && c.writes == 2)

            // Every rapid tap must take effect, including reversal during a POST.
            let savedBefore = post().isSaved
            let savedFirst = vm.toggleSave(for: id)
            precondition(post().isSaved != savedBefore)
            try await Task.sleep(nanoseconds: 40_000_000)
            let savedReverse = vm.toggleSave(for: id)
            precondition(post().isSaved == savedBefore)
            let s1 = await savedFirst.value; let s2 = await savedReverse.value
            precondition(s1 && s2 && post().isSaved == savedBefore)
            let likedBefore = post().isLiked
            let likedFirst = vm.toggleLike(for: id)
            try await Task.sleep(nanoseconds: 40_000_000)
            let likedReverse = vm.toggleLike(for: id)
            precondition(post().isLiked == likedBefore)
            let l1 = await likedFirst.value; let l2 = await likedReverse.value
            precondition(l1 && l2)

            // Optimistic comments/replies can themselves be liked before the create responds.
            try await configure()
            let send = vm.addComment(to: id, text: "Root comment")
            precondition(post().comments.count == 1)
            let temp = post().comments[0].id
            let rootLike = vm.toggleLikeComment(postId: id, commentId: temp)
            let reply = vm.addReply(to: id, commentId: temp, text: "Nested reply")
            precondition(post().comments[0].replies.count == 1)
            let replyTemp = post().comments[0].replies[0].id
            let replyLike = vm.toggleLikeComment(postId: id, commentId: replyTemp)
            precondition(post().comments[0].isLiked && post().comments[0].replies[0].isLiked)
            let r1 = await send.value; let r2 = await rootLike.value
            let r3 = await reply.value; let r4 = await replyLike.value
            precondition(r1 && r2 && r3 && r4)
            precondition(!post().comments[0].id.hasPrefix("pending-") && !post().comments[0].replies[0].id.hasPrefix("pending-"))
            precondition(post().comments[0].isLiked && post().comments[0].replies[0].isLiked && post().isSaved)
            c = try await counts(); precondition(c.detailReads == 0 && c.writes == 4)
            let refreshed = CommunityViewModel()
            await refreshed.loadBackend()
            let stored = refreshed.posts.first { $0.id == id }!
            precondition(stored.comments[0].replies.count == 1 && stored.comments[0].isLiked && stored.comments[0].replies[0].isLiked)
            precondition(stored.isSaved == post().isSaved && stored.isLiked == post().isLiked)

            let report = vm.reportComment(postID: id, commentID: post().comments[0].id)
            let duplicateReport = vm.reportComment(postID: id, commentID: post().comments[0].id)
            let reported = await report.value
            let duplicateReported = await duplicateReport.value
            precondition(reported && duplicateReported)
            struct ReportCount: Decodable { let count: Int }
            let reportCount: ReportCount = try await APIClient.get("__test_community_reports", query: APIClient.deviceQuery())
            precondition(reportCount.count == 1)
            try await configure(CommunityScenario(fail: true))
            let reportFailed = await vm.reportComment(postID: id, commentID: post().comments[0].id).value
            precondition(!reportFailed)
            let afterFailure: ReportCount = try await APIClient.get("__test_community_reports", query: APIClient.deviceQuery())
            precondition(afterFailure.count == 1)
            try await configure()

            // Like a comment twice while the first request is pending.
            let rootID = post().comments[0].id
            let c1 = vm.toggleLikeComment(postId: id, commentId: rootID)
            precondition(!post().comments[0].isLiked)
            try await Task.sleep(nanoseconds: 40_000_000)
            let c2 = vm.toggleLikeComment(postId: id, commentId: rootID)
            precondition(post().comments[0].isLiked)
            let cr1 = await c1.value; let cr2 = await c2.value
            precondition(cr1 && cr2)

            try await configure()
            let shares = post().sharesCount
            let share1 = vm.incrementShare(for: id); let share2 = vm.incrementShare(for: id)
            precondition(post().sharesCount == shares + 2)
            let sh1 = await share1.value; let sh2 = await share2.value
            precondition(sh1 && sh2 && post().sharesCount == shares + 2)
            c = try await counts(); precondition(c.detailReads == 0 && c.writes == 2)
            let follow1 = vm.toggleFollowCompany(name: "Test Company")
            precondition(vm.isFollowing(companyName: "Test Company"))
            try await Task.sleep(nanoseconds: 40_000_000)
            let follow2 = vm.toggleFollowCompany(name: "Test Company")
            precondition(!vm.isFollowing(companyName: "Test Company"))
            let f1 = await follow1.value; let f2 = await follow2.value
            precondition(f1 && f2 && !vm.isFollowing(companyName: "Test Company"))
            let f3 = await vm.toggleFollowCompany(name: "Test Company").value
            precondition(f3 && vm.isFollowing(companyName: "Test Company"))
            await refreshed.loadBackend()
            precondition(refreshed.isFollowing(companyName: "Test Company"))

            let coldName = "Cold company fixture"
            let coldFollow = vm.toggleFollowCompany(name: coldName)
            precondition(vm.isFollowing(companyName: coldName))
            let coldSaved = await coldFollow.value
            precondition(coldSaved && vm.companies.contains { $0.name == coldName && $0.isFollowing })
            let coldUnfollowed = await vm.toggleFollowCompany(name: coldName).value
            precondition(coldUnfollowed && !vm.isFollowing(companyName: coldName))

            // Deletion is immediate, including deletion before a new comment is acknowledged.
            try await configure()
            let removeReply = vm.deleteComment(postId: id, commentId: post().comments[0].replies[0].id)
            precondition(post().comments[0].replies.isEmpty)
            let removedReply = await removeReply.value; precondition(removedReply)
            let removeRoot = vm.deleteComment(postId: id, commentId: rootID)
            precondition(post().comments.isEmpty)
            let removedRoot = await removeRoot.value; precondition(removedRoot)
            let createPending = vm.addComment(to: id, text: "Remove before acknowledgement")
            let pendingID = post().comments[0].id
            let deletePending = vm.deleteComment(postId: id, commentId: pendingID)
            precondition(post().comments.isEmpty)
            let cp = await createPending.value; let dp = await deletePending.value
            precondition(cp && dp && post().comments.isEmpty)
            c = try await counts(); precondition(c.detailReads == 0)
            await refreshed.loadBackend()
            precondition(refreshed.posts.first { $0.id == id }!.comments.isEmpty)

            let invalidReply = await vm.addReply(to: id, commentId: "missing-comment", text: "Keep draft").value
            precondition(!invalidReply && BackendSession.shared.lastError != nil && post().comments.isEmpty)

            // Failure rollback and safe reload cannot leave phantom rows or changed counters.
            try await configure(CommunityScenario(fail: true))
            let savedState = post().isSaved
            let rejectSave = vm.toggleSave(for: id)
            precondition(post().isSaved != savedState)
            let rejectedSave = await rejectSave.value
            precondition(!rejectedSave && post().isSaved == savedState)
            let rejectedComment = vm.addComment(to: id, text: "Must not remain")
            precondition(post().comments.count == 1)
            let rejected = await rejectedComment.value
            precondition(!rejected && post().comments.isEmpty)
            let countBefore = post().sharesCount
            let failedShare = await vm.incrementShare(for: id).value
            precondition(!failedShare && post().sharesCount == countBefore)

            // Lost responses are reconciled by reads, with no automatic POST replay.
            try await configure(CommunityScenario(failAfterCommit: true))
            let lost = await vm.addComment(to: id, text: "Committed with lost response").value
            precondition(!lost && post().comments.count == 1 && post().comments[0].text == "Committed with lost response")
            c = try await counts(); precondition(c.writes == 1 && c.detailReads == 1)
            try await configure(CommunityScenario(fail: true))
            let failedDelete = vm.deleteComment(postId: id, commentId: post().comments[0].id)
            precondition(post().comments.isEmpty)
            let deleted = await failedDelete.value
            precondition(!deleted && post().comments.count == 1)

            try await configure()
            let newestSaved = await vm.addComment(to: id, text: "Newest comment").value
            precondition(newestSaved && post().comments[0].text == "Newest comment")
            await refreshed.loadBackend()
            precondition(refreshed.posts.first { $0.id == id }!.comments[0].text == "Newest comment")

            // Initial detail reads are concurrent but bounded, preserving feed ordering.
            try await configure(CommunityScenario(delay: 0))
            for index in 0..<5 {
                let p = DiscussionPost(id: UUID().uuidString, type: .generalDiscussion, authorName: "You", timeAgo: "Just now", title: "Extra \(index)", excerpt: "Fixture", fullContent: "Fixture")
                let created = await vm.publishBackend(p).value; precondition(created)
            }
            try await configure(CommunityScenario(delay: 0, readDelay: 0.08))
            await vm.loadBackend()
            c = try await counts()
            precondition(c.maxActiveDetails > 1 && c.maxActiveDetails <= 4 && c.detailReads == 6)
            let summaries = try await AlineAPI.discussions()
            precondition(vm.posts.map(\.id) == summaries.map(\.id))
            print("PASS: Community rapid likes/saves/follows, pending comments/replies and their likes, deletion, sharing, persistence, failure/lost-response recovery, no success-path detail reloads, bounded initial reads.")
        }
    }
}
