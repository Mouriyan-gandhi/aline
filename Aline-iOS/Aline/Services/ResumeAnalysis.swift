import Foundation
import PDFKit
import Vision
import zlib
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Local extraction only: no resume is sent to an AI provider for parsing.
enum ResumeAnalysis {
    static let version = 1
    static let textLimit = 80_000
    enum AnalysisError: LocalizedError {
        case unreadable, invalidDOCX, tooManyPages, ocrUnavailable
        var errorDescription: String? {
            switch self {
            case .unreadable: return "No readable text was found in this resume. Try a clearer PDF or a DOCX file."
            case .invalidDOCX: return "This DOCX could not be read. Save it again as a standard, unlocked DOCX or PDF."
            case .tooManyPages: return "For resume analysis, select a document with no more than 20 pages."
            case .ocrUnavailable: return "Text recognition couldn’t run on this device. Try the resume on your iPhone, or upload a PDF with selectable text or a DOCX file."
            }
        }
    }

    static func pdfText(_ data: Data) throws -> String {
        guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else { throw ResumeSource.ImportError.invalidPDF }
        guard pdf.pageCount <= 20 else { throw AnalysisError.tooManyPages }
        var output = ""
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            guard let page = pdf.page(at: index) else { continue }
            output += try autoreleasepool {
                var text = visualText(page)
                if text.filter(\.isLetter).count < 12 {
                    let image = page.thumbnail(of: CGSize(width: 1700, height: 2200), for: .mediaBox)
                    #if canImport(UIKit)
                    let cgImage = image.cgImage
                    #else
                    let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    #endif
                    if let cgImage {
                        var request = VNRecognizeTextRequest()
                        request.recognitionLevel = .accurate
                        request.usesLanguageCorrection = true
                        do { try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request]) }
                        catch {
                            // A CPU fallback also supports devices where the GPU route fails.
                            request = VNRecognizeTextRequest()
                            request.recognitionLevel = .accurate
                            request.usesLanguageCorrection = true
                            request.usesCPUOnly = true
                            do { try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request]) }
                            catch { throw AnalysisError.ocrUnavailable }
                        }
                        let recognized = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                        if recognized.filter(\.isLetter).count > text.filter(\.isLetter).count { text = recognized }
                    }
                }
                return text + "\n"
            }
            if output.count >= textLimit { break }
        }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AnalysisError.unreadable }
        return String(output.prefix(textLimit))
    }

    /// PDF content-stream order often separates right-aligned dates from their entries.
    private static func visualText(_ page: PDFPage) -> String {
        guard let selection = page.selection(for: page.bounds(for: .mediaBox)) else { return page.string ?? "" }
        let parts = selection.selectionsByLine().compactMap { part -> (CGRect, String)? in
            guard let text = part.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return (part.bounds(for: page), text)
        }.sorted { a, b in abs(a.0.midY - b.0.midY) > 2 ? a.0.midY > b.0.midY : a.0.minX < b.0.minX }
        var rows: [[(CGRect, String)]] = []
        for part in parts {
            if let last = rows.last?.first, abs(last.0.midY - part.0.midY) <= max(2, min(last.0.height, part.0.height) * 0.35) {
                rows[rows.count - 1].append(part)
            } else { rows.append([part]) }
        }
        return rows.map { $0.sorted { $0.0.minX < $1.0.minX }.map(\.1).joined(separator: "\t") }.joined(separator: "\n")
    }

    static func docxText(_ data: Data) throws -> String {
        // Read only word/document.xml from a bounded, ordinary ZIP. Never extract paths.
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 2 <= data.count else { throw AnalysisError.invalidDOCX }
            return Int(data[i]) | Int(data[i + 1]) << 8
        }
        func u32(_ i: Int) throws -> Int { try u16(i) | (u16(i + 2) << 16) }
        guard data.count >= 22 else { throw AnalysisError.invalidDOCX }
        var end: Int?
        for i in stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1) {
            if try u32(i) == 0x06054b50, try i + 22 + u16(i + 20) == data.count { end = i; break }
        }
        guard let end, try u16(end + 4) == 0, try u16(end + 6) == 0 else { throw AnalysisError.invalidDOCX }
        let count = try u16(end + 10), start = try u32(end + 16)
        guard count < 10_000, start < end else { throw AnalysisError.invalidDOCX }
        var offset = start
        for _ in 0..<count {
            guard try u32(offset) == 0x02014b50 else { throw AnalysisError.invalidDOCX }
            let flags = try u16(offset + 8), method = try u16(offset + 10)
            let checksum = try u32(offset + 16), compressedSize = try u32(offset + 20), size = try u32(offset + 24)
            let nameSize = try u16(offset + 28), extra = try u16(offset + 30), comment = try u16(offset + 32)
            let local = try u32(offset + 42), nameStart = offset + 46
            guard nameStart + nameSize + extra + comment <= end else { throw AnalysisError.invalidDOCX }
            let name = String(data: data.subdata(in: nameStart..<(nameStart + nameSize)), encoding: .utf8)
            offset = nameStart + nameSize + extra + comment
            guard name == "word/document.xml" else { continue }
            guard flags & 1 == 0, size > 0, size <= 5 * 1024 * 1024,
                  compressedSize <= data.count, try u32(local) == 0x04034b50 else { throw AnalysisError.invalidDOCX }
            let payloadStart = try local + 30 + u16(local + 26) + u16(local + 28)
            guard payloadStart >= 0, payloadStart + compressedSize <= start else { throw AnalysisError.invalidDOCX }
            let compressed = data.subdata(in: payloadStart..<(payloadStart + compressedSize))
            var xml: Data
            if method == 0 { xml = compressed }
            else if method == 8 {
                var stream = z_stream()
                guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw AnalysisError.invalidDOCX }
                defer { inflateEnd(&stream) }
                xml = Data(count: size)
                let status = xml.withUnsafeMutableBytes { output in
                    compressed.withUnsafeBytes { input in
                        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                        stream.avail_in = uInt(compressed.count)
                        stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                        stream.avail_out = uInt(size)
                        return inflate(&stream, Z_FINISH)
                    }
                }
                guard status == Z_STREAM_END, stream.total_out == size else { throw AnalysisError.invalidDOCX }
            } else { throw AnalysisError.invalidDOCX }
            guard xml.count == size else { throw AnalysisError.invalidDOCX }
            let actual = xml.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(xml.count)) }
            guard actual == checksum else { throw AnalysisError.invalidDOCX }
            guard let markup = String(data: xml, encoding: .utf8),
                  !markup.localizedCaseInsensitiveContains("<!DOCTYPE"),
                  !markup.localizedCaseInsensitiveContains("<!ENTITY") else { throw AnalysisError.invalidDOCX }
            let delegate = WordText()
            let parser = XMLParser(data: xml)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            guard parser.parse() else { throw AnalysisError.invalidDOCX }
            let result = String(delegate.text.prefix(textLimit))
            guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AnalysisError.unreadable }
            return result
        }
        throw AnalysisError.invalidDOCX
    }

    private final class WordText: NSObject, XMLParserDelegate {
        var text = ""
        private var capture = false
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if name == "w:t" { capture = true }
            if name == "w:tab" { text += "\t" }
            if name == "w:br" { text += "\n" }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if capture && text.count < ResumeAnalysis.textLimit { text += string.prefix(ResumeAnalysis.textLimit - text.count) } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "w:t" { capture = false }
            if name == "w:p" { text += "\n" }
        }
    }

    private enum Section: String { case header, summary, education, experience, projects, skills, achievements, languages, interests, quote, other }
    private static let headings: [Section: [String]] = [
        .summary: ["summary", "professional summary", "profile", "objective", "about me"],
        .education: ["education", "academic qualifications", "academic background"],
        .experience: ["experience", "work experience", "professional experience", "internships", "employment"],
        .projects: ["projects", "personal projects", "academic projects", "selected projects", "technical projects"],
        .skills: ["skills", "technical skills", "technical expertise", "core competencies"],
        .achievements: ["achievements", "certifications", "awards", "achievements certifications", "achievements and certifications", "awards achievements"],
        .languages: ["languages", "spoken languages"],
        .interests: ["interests", "passions", "hobbies", "areas of interest"],
        .quote: ["favorite quote", "favourite quote"],
        .other: ["position of responsibility", "positions of responsibility", "leadership", "references"]
    ]
    private static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func first(_ pattern: String, in text: String) -> String {
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return "" }
        return String(text[range])
    }
    private static let periodPattern = #"(?:(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+)?(?:19|20)\d{2}(?:\s*[-–—]\s*(?:(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+)?(?:(?:19|20)\d{2}|Present|Current))?"#
    private static func isBullet(_ line: String) -> Bool { line.range(of: #"^[•●▪◦‣\-*]\s*"#, options: .regularExpression) != nil }
    private static func stripBullet(_ line: String) -> String { clean(line.replacingOccurrences(of: #"^[•●▪◦‣\-*]\s*"#, with: "", options: .regularExpression)) }

    static func extractedSkills(_ text: String, explicit: [String]) -> [String] {
        var values = SkillVocabulary.all.filter { skill in
            let term = NSRegularExpression.escapedPattern(for: skill)
            return text.range(of: "(?<![\\p{L}\\p{N}+#])" + term + "(?![\\p{L}\\p{N}+#])", options: skill.count <= 2 ? [.regularExpression] : [.regularExpression, .caseInsensitive]) != nil
        }
        for line in explicit where !line.lowercased().hasPrefix("areas of interest") {
            let content = line.components(separatedBy: ":").dropFirst().joined(separator: ":")
            for item in (content.isEmpty ? line : content).components(separatedBy: CharacterSet(charactersIn: ",;|")) {
                let value = clean(stripBullet(item))
                if !value.isEmpty, value.count <= 55, !value.contains("@"), !values.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) { values.append(value) }
            }
        }
        return Array(values.prefix(80))
    }

    static func apply(text: String, to input: ResumeDocument) -> ResumeDocument {
        let text = String(text.prefix(textLimit)).replacingOccurrences(of: "\r", with: "\n")
        let lines = text.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty }
        var sections: [Section: [String]] = [:]
        var section = Section.header
        for line in lines {
            let title = line.components(separatedBy: ":")[0].lowercased().replacingOccurrences(of: "&", with: " ").replacingOccurrences(of: #"[^a-z ]"#, with: "", options: .regularExpression).split(separator: " ").joined(separator: " ")
            if section == .skills, line.contains(":"), !["skills", "technical skills"].contains(title) {
                sections[.skills, default: []].append(line)
                continue
            }
            if let key = headings.first(where: { $0.value.contains(title) })?.key {
                section = key
                if let colon = line.firstIndex(of: ":"), !clean(String(line[line.index(after: colon)...])).isEmpty { sections[section, default: []].append(clean(String(line[line.index(after: colon)...]))) }
            } else { sections[section, default: []].append(line) }
        }
        var doc = input
        doc.sourceText = text
        doc.analysisVersion = version
        let header = (sections[.header] ?? []).joined(separator: "\n")
        var contact = ResumeContact()
        let name = sections[.header]?.first ?? ""
        if name.count <= 90, (2...6).contains(name.split(whereSeparator: \.isWhitespace).count), !name.contains("@"), name.range(of: #"\d"#, options: .regularExpression) == nil { contact.name = name }
        contact.email = first(#"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, in: header)
        contact.phone = first(#"(?:\+\d{1,3}[- .]?)?(?:\(?\d{3,5}\)?[- .]?){2,4}\d{3,5}"#, in: header)
        contact.linkedin = first(#"(?:https?://)?(?:www\.)?linkedin\.com/in/[A-Z0-9_\-/%]+"#, in: header)
        contact.github = first(#"(?:https?://)?(?:www\.)?github\.com/[A-Z0-9_\-]+"#, in: header)
        let links = header.components(separatedBy: .whitespacesAndNewlines).filter { $0.hasPrefix("https://") && !$0.localizedCaseInsensitiveContains("linkedin.com") && !$0.localizedCaseInsensitiveContains("github.com") }
        contact.portfolio = links.first ?? ""
        contact.location = first(#"[A-Z][A-Za-z ]+,\s*(?:India|United States|USA|Canada|United Kingdom|UK|Australia)\b"#, in: header)
        doc.contact = contact
        var facts = ResumeAdditionalFacts()
        facts.languages = sections[.languages] ?? []
        facts.interests = sections[.interests] ?? []
        for line in sections[.skills] ?? [] where line.lowercased().hasPrefix("areas of interest:") {
            facts.interests += line.components(separatedBy: ":").dropFirst().joined(separator: ":").components(separatedBy: ",").map(clean)
        }
        facts.certifications = (sections[.achievements] ?? []).filter { $0.range(of: #"certif|Coursera|NPTEL|specialization|course"#, options: [.regularExpression, .caseInsensitive]) != nil }
        facts.quote = (sections[.quote] ?? []).joined(separator: "\n")
        doc.additionalFacts = facts
        doc.summary = (sections[.summary] ?? []).joined(separator: " ")
        doc.skills = extractedSkills(text, explicit: sections[.skills] ?? [])
        doc.skillLines = (sections[.skills] ?? []).compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return ResumeSkillLine(clean(String(line[..<colon])), clean(String(line[line.index(after: colon)...])))
        }
        if doc.skillLines?.isEmpty == true { doc.skillLines = nil }
        doc.achievements = (sections[.achievements] ?? []).filter { $0.count > 12 && !first(periodPattern, in: $0).elementsEqual($0) }.map(stripBullet)
        var education: [ResumeEducation] = []
        for line in sections[.education] ?? [] {
            let institution = first(#"[^\t|]*(?:University|Institute|College|School|Academy|SRMIST)[^\t|]*"#, in: line)
            let degree = first(#"(?:Bachelor|Master|B\.?\s?Tech|M\.?\s?Tech|B\.?E\.?|B\.?Sc|M\.?Sc|Ph\.?D|Diploma|Higher Secondary|Senior Secondary|Class XII|Class X)\b[^\t|]*"#, in: line)
            let period = first(periodPattern, in: line)
            if !institution.isEmpty && (education.isEmpty || !degree.isEmpty || !education.last!.degree.isEmpty) {
                var school = institution
                if !degree.isEmpty, let r = school.range(of: degree) { school = clean(String(school[..<r.lowerBound])) }
                education.append(ResumeEducation(id: UUID().uuidString, institution: clean(school.replacingOccurrences(of: period, with: "")), degree: clean(degree.replacingOccurrences(of: period, with: "")), period: period, location: "", details: ""))
            } else if !education.isEmpty {
                if !degree.isEmpty { education[education.count - 1].degree = degree }
                if !period.isEmpty { education[education.count - 1].period = period }
                if degree.isEmpty && period.isEmpty { education[education.count - 1].details += (education.last!.details.isEmpty ? "" : "\n") + line }
            } else if !degree.isEmpty { education.append(ResumeEducation(id: UUID().uuidString, institution: "", degree: degree, period: period, location: "", details: "")) }
        }
        doc.education = education
        doc.experiences = blocks(sections[.experience] ?? []).map { block in
            let header = block.headers.joined(separator: "\t")
            let period = first(periodPattern, in: header)
            let parts = header.replacingOccurrences(of: period, with: "").components(separatedBy: CharacterSet(charactersIn: "\t|")).map(clean).filter { !$0.isEmpty }
            let role = parts.first { $0.range(of: #"\b(Intern|Developer|Engineer|Analyst|Researcher|Assistant|Manager|Designer|Consultant)\b"#, options: [.regularExpression, .caseInsensitive]) != nil } ?? ""
            let company = parts.first { $0 != role } ?? ""
            return ResumeExperience(id: UUID().uuidString, company: company, role: role, period: period, location: "", bullets: block.bullets)
        }
        doc.projects = blocks(sections[.projects] ?? []).map { block in
            let parts = block.headers.joined(separator: " ").components(separatedBy: "|").map(clean)
            return ResumeProject(id: UUID().uuidString, title: parts.first ?? "", techStack: parts.dropFirst().filter { !$0.lowercased().hasPrefix("github") }.joined(separator: " | "), bullets: block.bullets)
        }
        return doc
    }

    private struct Block { var headers: [String] = []; var bullets: [String] = [] }
    private static func blocks(_ lines: [String]) -> [Block] {
        var result: [Block] = [], current = Block()
        for (i, line) in lines.enumerated() {
            if isBullet(line) { current.bullets.append(stripBullet(line)); continue }
            let next = i + 1 < lines.count ? lines[i + 1] : ""
            let newHeader = line.contains("|") || line.contains("\t") || (!first(periodPattern, in: line).isEmpty && line.count < 150) || (!first(periodPattern, in: next).isEmpty && line.count < 110)
            if !current.bullets.isEmpty && newHeader { result.append(current); current = Block() }
            if current.bullets.isEmpty { current.headers.append(line) }
            else { current.bullets[current.bullets.count - 1] += " " + line }
        }
        if !current.headers.isEmpty || !current.bullets.isEmpty { result.append(current) }
        return result.filter { !$0.headers.isEmpty }
    }
}

extension ResumeAnalysis {
    /// Only fill empty profile sections; explicit profile edits and onboarding preferences win.
    static func merge(_ document: ResumeDocument, into request: inout ProfileUpdateRequest, existing: ProfileDTO) {
        func empty(_ value: String?) -> Bool { (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if empty(existing.name), let name = document.contact?.name, !name.isEmpty { request.name = name }
        if empty(existing.bio), !document.summary.isEmpty { request.bio = document.summary }
        if let education = document.education.first {
            if empty(existing.institution), !education.institution.isEmpty { request.institution = education.institution }
            if empty(existing.education), !education.degree.isEmpty { request.education = education.degree }
            if existing.graduationYear == nil {
                let years = education.period.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init).filter { (1950...2100).contains($0) }
                if let last = years.last { request.graduationYear = .some(last) }
            }
        }
        if empty(existing.linkedin), let link = document.contact?.linkedin, !link.isEmpty { request.linkedin = link }
        if empty(existing.github), let link = document.contact?.github, !link.isEmpty { request.github = link }
        if empty(existing.portfolio), let link = document.contact?.portfolio, !link.isEmpty { request.portfolio = link }
        var skills = existing.skills
        for skill in document.skills where !skills.contains(where: { $0.caseInsensitiveCompare(skill) == .orderedSame }) { skills.append(skill) }
        if skills != existing.skills { request.skills = skills }
        if existing.experience.isEmpty, !document.experiences.isEmpty {
            request.experience = document.experiences.map { entry in
                var result = ProfileExperienceDTO()
                result.id = entry.id; result.title = entry.role; result.organization = entry.company
                result.location = entry.location; result.dateRange = entry.period; result.bullets = entry.bullets
                return result
            }
        }
        if existing.projects.isEmpty, !document.projects.isEmpty {
            request.projects = document.projects.map { entry in
                var result = ProfileProjectDTO()
                result.id = entry.id; result.name = entry.title; result.techStack = entry.techStack; result.bullets = entry.bullets
                return result
            }
        }
    }
}
