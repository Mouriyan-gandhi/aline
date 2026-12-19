import Foundation
import CoreGraphics
import CoreText
import PDFKit

@main
struct ResumeAnalysisSmoke {
    @MainActor
    static func main() async throws {
        let source = """
        Jane Example
        jane@example.test | +91 9876543210 | github.com/jane-example
        Education
        Example University\tBachelor of Computer Science\t2022 – 2026
        Experience
        Example Ltd\tJan 2024 – Dec 2024
        Software Engineer
        • Built a Python service with PostgreSQL.
        Reduced repeated queries through caching.
        Projects
        Calendar | Swift, SQL\t2025
        • Built an iOS calendar with SwiftUI.
        Technical Skills
        Languages: Python, Swift, SQL, C++
        Tools: PostgreSQL, Git
        Achievements & Certifications
        Won a university hackathon.
        """
        let document = ResumeAnalysis.apply(text: source, to: .blank())
        precondition(document.contact?.email == "jane@example.test")
        precondition(document.contact?.name == "Jane Example")
        precondition(document.education.count == 1 && document.education[0].period.contains("2026"))
        precondition(document.experiences.count == 1 && document.experiences[0].role == "Software Engineer")
        precondition(document.experiences[0].bullets.count == 1 && document.experiences[0].bullets[0].contains("Reduced repeated"))
        precondition(document.projects.count == 1 && document.projects[0].title == "Calendar")
        precondition(document.skills.contains("Python") && document.skills.contains("Swift") && document.skills.contains("C++"))
        precondition(!document.skills.contains("C"))
        let encoded = try APIClient.encoder.encode(ResumeRecord(document))
        let roundtrip = try APIClient.decoder.decode(ResumeRecord.self, from: encoded).document
        precondition(roundtrip.contact == document.contact && roundtrip.sourceText == source)
        let profile = try APIClient.decoder.decode(ProfileDTO.self, from: Data(#"{"username":"fixture","skills":["Rust"],"experience":[],"projects":[],"achievements":[],"name":"User-entered name"}"#.utf8))
        var request = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
        ResumeAnalysis.merge(document, into: &request, existing: profile)
        precondition(request.name == nil && request.skills?.contains("Rust") == true && request.skills?.contains("Swift") == true)
        precondition(request.experience?.count == 1 && request.graduationYear! == 2026)
        // Exercise real DTO storage and the server recommendation path after profile merge.
        try await DeviceIdentity.identityContext.withValue(UUID().uuidString) {
            let existing = try await AlineAPI.profile()
            var update = ProfileUpdateRequest(deviceId: DeviceIdentity.deviceID)
            ResumeAnalysis.merge(document, into: &update, existing: existing)
            _ = try await AlineAPI.updateProfile(update)
            let stored = try await AlineAPI.profile()
            precondition(stored.skills.contains("Python") && stored.experience.count == 1)
            let matches = try await AlineAPI.recommendations()
            precondition(matches.results.first?.matchedSkills.contains("Python") == true)
        }
        if let path = ProcessInfo.processInfo.environment["ALINE_REAL_RESUME_TEST"] {
            let file = try ResumeSource.prepare(URL(fileURLWithPath: path))
            let actual = ResumeSource.document(for: file)
            precondition(actual.contact?.email.contains("@") == true)
            precondition(actual.education.contains { $0.period.contains("2028") })
            precondition(actual.experiences.count >= 1 && actual.projects.count >= 4)
            precondition(actual.skills.contains("Python") && actual.skills.contains("Swift"))
            print("HK_AMAZ analysis: education=\(actual.education.count), experience=\(actual.experiences.count), projects=\(actual.projects.count), skills=\(actual.skills.count); original bytes preserved. Contact values not printed.")
        }
        if let path = ProcessInfo.processInfo.environment["ALINE_DOCX_TEST"] {
            let file = try ResumeSource.prepare(URL(fileURLWithPath: path))
            let parsed = ResumeSource.document(for: file)
            precondition(file.text.contains("Jane Example") && parsed.skills.contains("Python"))
        }
        // A raster-only PDF exercises Vision instead of PDF text-layer extraction.
        let width = 1400, height = 1000
        let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1)); bitmap.fill(CGRect(x: 0,y: 0,width: width,height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        for (i, value) in ["Jane Example", "Technical Skills", "Python, Swift, PostgreSQL"].enumerated() {
            let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
            bitmap.textPosition = CGPoint(x: 70, y: 850 - i * 100); CTLineDraw(line, bitmap)
        }
        let image = bitmap.makeImage()!
        let bytes = NSMutableData()
        var box = CGRect(x:0,y:0,width:width,height:height)
        let context = CGContext(consumer: CGDataConsumer(data: bytes)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil); context.draw(image,in:box); context.endPDFPage(); context.closePDF()
        precondition(PDFDocument(data: bytes as Data)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false)
        do {
            let recognized = try ResumeAnalysis.pdfText(bytes as Data)
            precondition(recognized.localizedCaseInsensitiveContains("Python"))
            print("Scanned PDF OCR passed using a raster-only local fixture.")
        } catch ResumeAnalysis.AnalysisError.ocrUnavailable {
            print("SKIP real OCR execution: Vision is unavailable in this command-line environment; the app returns its explicit OCR-unavailable error. Device verification remains required.")
        }
        print("Resume analysis passed: structured sections, factual contact data, line wrapping, profile merge, recommendation skills, Codable storage and optional real PDF/DOCX checks.")
    }
}
