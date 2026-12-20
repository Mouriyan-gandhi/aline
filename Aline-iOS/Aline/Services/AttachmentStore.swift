import Foundation
import UniformTypeIdentifiers

@MainActor
enum AttachmentStore {
    struct Pending {
        let token = UUID()
        let filename: String
        let contentType: String
        let data: Data
    }
    static var pending: [String: Pending] = [:]

    static func stage(_ url: URL, id: String) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType ?? UTType(filenameExtension: url.pathExtension)
        guard let contentType = type?.preferredMIMEType,
              ["application/pdf", "image/jpeg", "image/png", "image/heic", "image/heif", "image/gif", "image/webp"].contains(contentType) else {
            throw AttachmentError.unsupported
        }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 8 * 1024 * 1024 { throw AttachmentError.tooLarge }
        let data = try Data(contentsOf: url)
        guard data.count <= 8 * 1024 * 1024 else { throw AttachmentError.tooLarge }
        pending[id] = Pending(filename: url.lastPathComponent, contentType: contentType, data: data)
        return url.lastPathComponent
    }

    static func upload(_ entry: Pending, id: String) async throws {
        struct Request: Encodable {
            let deviceId: String
            let filename: String
            let contentType: String
            let dataBase64: String
        }
        let request = Request(deviceId: DeviceIdentity.deviceID, filename: entry.filename, contentType: entry.contentType, dataBase64: entry.data.base64EncodedString())
        let _: EmptyResponse = try await APIClient.send("files/\(id)", method: "PUT", body: request)
    }

    static func download(_ id: String) async throws -> Data {
        try await APIClient.raw("files/\(id)", method: "GET", query: APIClient.deviceQuery(), body: Optional<Int>.none)
    }

    enum AttachmentError: LocalizedError {
        case unsupported, tooLarge
        var errorDescription: String? {
            switch self {
            case .unsupported: return "The attachment format is unsupported by the backend."
            case .tooLarge: return "The attachment exceeds the backend's 8 MiB limit."
            }
        }
    }
}

extension AttachmentStore {
    static func previewFile(id: String, filename: String) async throws -> URL {
        let data = try await download(id)
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AlineAttachmentPreview").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = URL(fileURLWithPath: filename).lastPathComponent
        let url = folder.appendingPathComponent(name.isEmpty ? "Attachment" : name)
        try data.write(to: url, options: .atomic)
        return url
    }
    static func removePreview(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().lastPathComponent == "AlineAttachmentPreview" else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
