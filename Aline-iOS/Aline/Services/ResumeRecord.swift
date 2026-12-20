import SwiftUI
import PDFKit
import UniformTypeIdentifiers

public struct ResumeContact: Codable, Hashable, Sendable {
    var name = ""
    var email = ""
    var phone = ""
    var location = ""
    var linkedin = ""
    var github = ""
    var portfolio = ""
}

public struct ResumeAdditionalFacts: Codable, Hashable, Sendable {
    var certifications: [String] = []
    var interests: [String] = []
    var languages: [String] = []
    var quote: String = ""
    var quoteAuthor: String = ""
}

/// Codable mirror of `ResumeDocument` — what's stored on the backend (`/resumes`) for each
/// document. ResumeDocument itself carries a SwiftUI `Color` and isn't Codable, so the card
/// color travels as an index into `ResumeRecord.cardPalette`.
struct ResumeRecord: Codable, Hashable {
    struct Education: Codable, Hashable {
        var id: String
        var institution: String
        var degree: String
        var period: String
        var location: String
        var details: String
    }

    struct Experience: Codable, Hashable {
        var id: String
        var company: String
        var role: String
        var period: String
        var location: String
        var bullets: [String]
    }

    struct Project: Codable, Hashable {
        var id: String
        var title: String
        var techStack: String
        var bullets: [String]
    }

    struct SkillLine: Codable, Hashable {
        var label: String
        var values: String
    }

    var id: String
    var title: String
    var fileName: String
    var uploadDate: String
    var lastModifiedDate: String
    var fileSize: String
    var isDefault: Bool
    var template: String
    var cardColorIndex: Int
    var targetCompany: String?
    var targetCompanySymbol: String?
    var matchScore: Int?
    var optimizationCount: Int
    var summary: String
    var experiences: [Experience]
    var projects: [Project]
    var skills: [String]
    var education: [Education]
    var achievements: [String]
    var secondPageSections: [String]?
    var skillLines: [SkillLine]?
    var softSkills: [String]?
    /// When the document was last saved, for "Modified …" labels — ISO 8601.
    var modifiedAt: String?
    var sourceContentType: String?
    var analysisVersion: Int?
    var sourceText: String?
    var contact: ResumeContact?
    var additionalFacts: ResumeAdditionalFacts?

    static let cardPalette: [Color] = [
        AlineTheme.cardSkyBlue, AlineTheme.cardYellow, AlineTheme.cardPeach,
        AlineTheme.cardMint, AlineTheme.cardLavender, AlineTheme.cardCoral,
    ]

    init(_ resume: ResumeDocument) {
        id = resume.id
        title = resume.title
        fileName = resume.fileName
        uploadDate = resume.uploadDate
        lastModifiedDate = resume.lastModifiedDate
        fileSize = resume.fileSize
        isDefault = resume.isDefault
        template = resume.selectedTemplate.rawValue
        cardColorIndex = Self.cardPalette.firstIndex(of: resume.cardColor) ?? 0
        targetCompany = resume.targetCompany
        targetCompanySymbol = resume.targetCompanySymbol
        matchScore = resume.matchScore
        optimizationCount = resume.optimizationCount
        summary = resume.summary
        experiences = resume.experiences.map {
            Experience(id: $0.id, company: $0.company, role: $0.role, period: $0.period, location: $0.location, bullets: $0.bullets)
        }
        projects = resume.projects.map { Project(id: $0.id, title: $0.title, techStack: $0.techStack, bullets: $0.bullets) }
        skills = resume.skills
        education = resume.education.map {
            Education(id: $0.id, institution: $0.institution, degree: $0.degree, period: $0.period, location: $0.location, details: $0.details)
        }
        achievements = resume.achievements
        secondPageSections = resume.secondPageSections.map { $0.map(\.rawValue).sorted() }
        skillLines = resume.skillLines?.map { SkillLine(label: $0.label, values: $0.values) }
        softSkills = resume.softSkills
        sourceContentType = resume.sourceContentType
        analysisVersion = resume.analysisVersion
        sourceText = resume.sourceText
        contact = resume.contact
        additionalFacts = resume.additionalFacts
        modifiedAt = ISO8601DateFormatter().string(from: Date())
    }

    var document: ResumeDocument {
        let doc = ResumeDocument(
            id: id,
            title: title,
            fileName: fileName,
            uploadDate: uploadDate,
            lastModifiedDate: modifiedAt.flatMap(RelativeTime.modifiedLabel(isoString:)) ?? lastModifiedDate,
            fileSize: fileSize,
            isDefault: isDefault,
            selectedTemplate: ResumeDocument.ResumeTemplate(rawValue: template) ?? .standard,
            cardColor: Self.cardPalette[((cardColorIndex % Self.cardPalette.count) + Self.cardPalette.count) % Self.cardPalette.count],
            targetCompany: targetCompany,
            targetCompanySymbol: targetCompanySymbol,
            matchScore: matchScore,
            optimizationCount: optimizationCount,
            summary: summary,
            experiences: experiences.map {
                ResumeExperience(id: $0.id, company: $0.company, role: $0.role, period: $0.period, location: $0.location, bullets: $0.bullets)
            },
            projects: projects.map { ResumeProject(id: $0.id, title: $0.title, techStack: $0.techStack, bullets: $0.bullets) },
            skills: skills,
            education: education.map {
                ResumeEducation(id: $0.id, institution: $0.institution, degree: $0.degree, period: $0.period, location: $0.location, details: $0.details)
            },
            achievements: achievements,
            sourceContentType: sourceContentType,
            analysisVersion: analysisVersion, sourceText: sourceText, contact: contact, additionalFacts: additionalFacts,
            secondPageSections: secondPageSections.map { Set($0.compactMap(ResumeSection.init(rawValue:))) },
            skillLines: skillLines?.map { ResumeSkillLine($0.label, $0.values) },
            softSkills: softSkills
        )
        return doc
    }
}

extension ResumeDocument {
    static func blank(id: String = UUID().uuidString) -> ResumeDocument {
        ResumeDocument(
            id: id, title: "", fileName: "Resume.pdf", uploadDate: "Just now", lastModifiedDate: "Just now",
            fileSize: "", isDefault: false, selectedTemplate: .standard, cardColor: ResumeRecord.cardPalette[0],
            targetCompany: nil, targetCompanySymbol: nil, matchScore: nil, optimizationCount: 0, summary: "",
            experiences: [], projects: [], skills: [], education: [], achievements: []
        )
    }

}


/// Original bytes are stored separately from editable JSON so resume lists stay small.
enum ResumeSource {
    static let maximumBytes = 50 * 1024 * 1024
    static let docxType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

    struct Prepared: Sendable {
        let filename: String
        let contentType: String
        let data: Data
        let text: String
    }

    enum ImportError: LocalizedError {
        case unsupported, tooLarge, invalidPDF, empty
        var errorDescription: String? {
            switch self {
            case .unsupported: return "Select a PDF or DOCX file."
            case .tooLarge: return "Select a file smaller than 50 MB."
            case .invalidPDF: return "This PDF could not be opened. Select an unlocked, valid PDF."
            case .empty: return "The selected file is empty."
            }
        }
    }

    static func prepare(_ url: URL) throws -> Prepared {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        guard ["pdf", "docx"].contains(ext) else { throw ImportError.unsupported }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumBytes else { throw ImportError.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ImportError.empty }
        guard data.count <= maximumBytes else { throw ImportError.tooLarge }
        let text = try ext == "pdf" ? ResumeAnalysis.pdfText(data) : ResumeAnalysis.docxText(data)
        return Prepared(filename: url.lastPathComponent, contentType: ext == "pdf" ? "application/pdf" : docxType,
                        data: data, text: text)
    }

    static func document(for file: Prepared, id: String = UUID().uuidString) -> ResumeDocument {
        var document = ResumeDocument.blank(id: id)
        document.title = URL(fileURLWithPath: file.filename).deletingPathExtension().lastPathComponent
        document.fileName = file.filename
        document.fileSize = ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)
        document.sourceContentType = file.contentType
        return ResumeAnalysis.apply(text: file.text, to: document)
    }

    static func upload(_ file: Prepared, document: ResumeDocument) async throws -> ResumeDocument {
        struct Request: Encodable {
            let deviceId: String
            let data: ResumeRecord
            let filename: String
            let contentType: String
            let dataBase64: String
        }
        let request = Request(deviceId: DeviceIdentity.deviceID, data: ResumeRecord(document), filename: file.filename,
                              contentType: file.contentType, dataBase64: file.data.base64EncodedString())
        let stored: StoredResumeDTO = try await APIClient.send("resumes/\(document.id)/source", method: "PUT", body: request, timeout: 120)
        return stored.data.document
    }

    static func download(_ document: ResumeDocument) async throws -> URL {
        let bytes = try await APIClient.raw("resumes/\(document.id)/source", method: "GET", query: APIClient.deviceQuery(), body: Optional<Int>.none)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AlineResumePreview").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = URL(fileURLWithPath: document.fileName).lastPathComponent
        let url = directory.appendingPathComponent(name.isEmpty ? "Resume.pdf" : name)
        try bytes.write(to: url, options: .atomic)
        return url
    }

    static func removePreview(_ url: URL) {
        let directory = url.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().lastPathComponent == "AlineResumePreview" else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}

extension ResumeViewModel {
    func importBackendResume(_ file: ResumeSource.Prepared) -> Task<Bool, Never> {
        var pending = ResumeSource.document(for: file)
        pending.isDefault = resumes.isEmpty
        let document = pending
        return BackendSession.shared.write("Upload resume") {
            let saved = try await ResumeSource.upload(file, document: document)
            return {
                self.resumes.removeAll { $0.id == saved.id }
                self.resumes.insert(saved, at: 0)
                self.activeResume = saved
                NotificationCenter.default.post(name: .resumeMatchingDidChange, object: nil)
            }
        }
    }
}


struct ResumePDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
enum ResumePDFExporter {
    enum ExportError: LocalizedError {
        case unavailable
        var errorDescription: String? { "The PDF couldn’t be prepared. Wait for the preview to load and try again." }
    }

    /// Draw the same measured pages as the preview, without its zoom or navigation controls.
    static func render(pages: [AnyView], layoutSize: CGSize) throws -> Data {
        guard !pages.isEmpty, layoutSize.width > 0, layoutSize.height > 0 else { throw ExportError.unavailable }
        let output = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw ExportError.unavailable }
        var rendered = 0
        for page in pages {
            let renderer = ImageRenderer(content: page.environment(\.colorScheme, .light))
            renderer.proposedSize = ProposedViewSize(layoutSize)
            renderer.render { _, draw in
                context.beginPDFPage(nil)
                context.saveGState()
                context.scaleBy(x: mediaBox.width / layoutSize.width, y: mediaBox.height / layoutSize.height)
                draw(context)
                context.restoreGState()
                context.endPDFPage()
                rendered += 1
            }
        }
        context.closePDF()
        let data = output as Data
        guard rendered == pages.count, let pdf = PDFDocument(data: data), pdf.pageCount == pages.count else {
            throw ExportError.unavailable
        }
        return data
    }
}


extension ResumeDocument {
    @MainActor var displayContact: ResumeContact {
        if let contact { return contact }
        var value = ResumeContact()
        value.name = UserDefaults.standard.string(forKey: "userFullName") ?? ""
        value.email = AuthSessionStorage.shared.read()?.user.email ?? ""
        value.phone = UserDefaults.standard.string(forKey: "userPhone") ?? ""
        value.location = UserDefaults.standard.string(forKey: "userLocation") ?? ""
        value.linkedin = UserDefaults.standard.string(forKey: "userLinkedIn") ?? ""
        value.github = UserDefaults.standard.string(forKey: "userGitHub") ?? ""
        return value
    }
}
