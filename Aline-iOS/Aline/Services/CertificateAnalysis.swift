import Foundation
import PDFKit
import Vision
import ImageIO

/// Reads only the selected attachment in memory. No network, model API or document logging.
enum CertificateAnalysis {
    struct Details: Equatable {
        var title: String?
        var issuer: String?
        var date: Date?
        var credentialURL: String?
        var isEmpty: Bool { title == nil && issuer == nil && date == nil && credentialURL == nil }
    }
    enum ReadError: LocalizedError {
        case unreadable, tooLarge, tooManyPages, unsupported, recognitionUnavailable
        var errorDescription: String? {
            switch self {
            case .unreadable: return "No readable certificate details were found. You can enter them manually."
            case .tooLarge: return "Select a certificate smaller than 8 MiB."
            case .tooManyPages: return "Automatic certificate reading supports up to 5 pages. You can still attach this file and enter the details manually."
            case .unsupported: return "This file couldn’t be read as a PDF or image. You can enter the details manually."
            case .recognitionUnavailable: return "Text recognition couldn’t run on this device. Try a clearer PDF with selectable text, or enter the details manually."
            }
        }
    }

    static func extract(data: Data, contentType: String, now: Date = Date()) throws -> Details {
        guard !data.isEmpty else { throw ReadError.unreadable }
        guard data.count <= 8 * 1024 * 1024 else { throw ReadError.tooLarge }
        try Task.checkCancellation()
        var text = ""
        if contentType == "application/pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else { throw ReadError.unreadable }
            guard pdf.pageCount <= 5 else { throw ReadError.tooManyPages }
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index) else { continue }
                text += try autoreleasepool {
                    let selected = page.selection(for: page.bounds(for: .mediaBox))
                    let lines = selected?.selectionsByLine().sorted { a, b in
                        let first = a.bounds(for: page), second = b.bounds(for: page)
                        return abs(first.midY - second.midY) > 3 ? first.midY > second.midY : first.minX < second.minX
                    }.compactMap(\.string).joined(separator: "\n") ?? page.string ?? ""
                    guard lines.filter(\.isLetter).count < 20 else { return lines + "\n" }
                    let thumbnail = page.thumbnail(of: CGSize(width: 1700, height: 2200), for: .mediaBox)
                    #if canImport(UIKit)
                    let image = thumbnail.cgImage
                    #else
                    let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    #endif
                    guard let image else { throw ReadError.unreadable }
                    return try recognize(image) + "\n"
                }
                if text.count >= 30_000 { break }
            }
        } else if contentType.hasPrefix("image/") {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ReadError.unsupported }
            // Bound decoded dimensions and apply EXIF orientation without decoding an enormous image.
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw ReadError.unreadable }
            text = try recognize(image)
        } else { throw ReadError.unsupported }
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ReadError.unreadable }
        return parse(String(text.prefix(30_000)), now: now)
    }

    private static func recognize(_ image: CGImage) throws -> String {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false // Keep credential names/URLs as printed.
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
        catch { throw ReadError.recognitionUnavailable }
        try Task.checkCancellation()
        return (request.results ?? []).compactMap { observation in
            guard let value = observation.topCandidates(1).first, value.confidence >= 0.55 else { return nil }
            return value.string
        }.joined(separator: "\n")
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let range = Range($0.range(at: $0.numberOfRanges > 1 ? 1 : 0), in: text) else { return nil }
            return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    private static func unique(_ values: [String]) -> String? {
        let clean = values.filter { !$0.isEmpty && $0.count <= 200 }
        let distinct = Set(clean.map { $0.lowercased() })
        return distinct.count == 1 ? clean.first : nil
    }

    static func parse(_ text: String, now: Date = Date()) -> Details {
        let rawLines = String(text.prefix(30_000)).components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var lines: [String] = []
        var index = 0
        while index < rawLines.count {
            let line = rawLines[index]
            let label = #"^(?:title|certificate title|certification title|course(?: name)?|program(?:me)?(?: name)?|issuer|issued by|awarded by|date of issue|issue date|issued on|completion date|date)\s*[:：]?$"#
            if index + 1 < rawLines.count, line.range(of: label, options: [.regularExpression,.caseInsensitive]) != nil,
               rawLines[index + 1].range(of: label, options: [.regularExpression,.caseInsensitive]) == nil {
                lines.append(line.trimmingCharacters(in: CharacterSet(charactersIn: ":：")) + ": " + rawLines[index + 1])
                index += 2
            } else { lines.append(line); index += 1 }
        }
        let joined = lines.joined(separator: "\n")
        let certificateHeadings = lines.filter { $0.range(of: #"^certificate(?: of (?:completion|achievement|participation|excellence))?$"#, options: [.regularExpression,.caseInsensitive]) != nil }
        guard certificateHeadings.count <= 1 else { return Details() }
        // A resume or a bundle of credentials is not a single certificate.
        let resumeHeadings = ["education", "experience", "work experience", "projects", "technical skills", "professional experience"]
        let headings = Set(lines.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":")) })
        guard headings.intersection(resumeHeadings).count < 2 else { return Details() }
        let certificateEvidence = joined.range(of: #"\b(certificate|certification|certified|credential|successfully completed|awarded to)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard certificateEvidence else { return Details() }
        var result = Details()
        let titleLabels = #"^(?:certificate title|certification title|course(?: name)?|program(?:me)?(?: name)?|title)\s*[:：]\s*(.+)$"#
        var titles = lines.flatMap { captures(titleLabels, in: $0) }
        if titles.isEmpty {
            for (index, line) in lines.enumerated() {
                let lower = line.lowercased()
                if lower.range(of: #"^(?:has )?(?:successfully completed(?: the course)?|completed the course|certificate (?:of completion )?for|certified in)\s*[:：]?\s*$"#, options: .regularExpression) != nil,
                   index + 1 < lines.count {
                    let next = lines[index + 1]
                    if !next.contains("@"), next.range(of: #"^(?:on|date|issued|by|this|an online|certificate)\b"#, options: [.regularExpression,.caseInsensitive]) == nil {
                        titles.append(next)
                    }
                }
                titles += captures(#"^(?:has successfully completed|successfully completed|completed the course|certificate for|certified in)\s+(.+)$"#, in: line)
            }
        }
        titles += lines.flatMap { captures(#"^certificate (?:in|for|of completion in|of completion for|of achievement in)\s+(.+)$"#, in: $0) }
        titles = titles.filter { !["the course", "a course", "an online course"].contains($0.lowercased()) }
        guard Set(titles.map { $0.lowercased() }).count <= 1 else { return Details() }
        result.title = unique(titles)
        var issuers = lines.flatMap { captures(#"^(?:issuer|issuing (?:organization|organisation|authority)|issued by|awarded by|offered by)\s*[:：]?\s+(.+)$"#, in: $0) }
        if issuers.isEmpty {
            issuers = lines.flatMap { captures(#"\bauthorized by\s+(.+?)(?:\s+and offered|\s+and delivered|$)"#, in: $0) }
        }
        result.issuer = unique(issuers)

        // Only a clearly labelled issue/completion/award date. Expiry and ambiguous numeric dates are not inferred.
        var dates: [Date] = []
        var uncertainDate = false
        for line in lines {
            guard line.range(of: #"\b(expir|valid until|valid through|birth)"#, options: [.regularExpression,.caseInsensitive]) == nil else { continue }
            if line.range(of: #"^issued by\b"#, options: [.regularExpression,.caseInsensitive]) != nil { continue }
            let candidates = captures(#"^(?:date(?: (?:of )?(?:issue|issuance|completion|award))?|issued(?: on)?|issue date|awarded on|completed on|completion date)\s*[:：]?\s+(.+)$"#, in: line)
            for candidate in candidates {
                if let date = parseDate(candidate, now: now) { dates.append(date) }
                else { uncertainDate = true }
            }
        }
        if !uncertainDate && Set(dates).count == 1 { result.date = dates.first }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let urls = (detector?.matches(in: joined, range: NSRange(joined.startIndex..., in: joined)) ?? []).compactMap { match -> String? in
            guard let range = Range(match.range, in: joined) else { return nil }
            let printed = String(joined[range])
            guard let url = URL(string: printed), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil,
                  let host = url.host, host.contains("."), !host.contains(":") else { return nil }
            // Do not turn every issuer homepage or unrelated link into a credential URL.
            let context = lines.first { $0.contains(printed) } ?? ""
            guard context.range(of: #"\b(verify|verification|credential|certificate)\b"#, options: [.regularExpression,.caseInsensitive]) != nil || url.path.range(of: #"/(verify|verification|credential|certificate)s?[/\-]"#, options: [.regularExpression,.caseInsensitive]) != nil else { return nil }
            return printed
        }
        result.credentialURL = unique(urls)
        return result
    }

    static func parseDate(_ value: String, now: Date = Date()) -> Date? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?<=\d)(st|nd|rd|th)\b"#, with: "", options: [.regularExpression,.caseInsensitive])
        // Reject partial dates instead of inventing a day or month.
        let numeric = captures(#"^(\d{1,2})[/-]\d{1,2}[/-]\d{4}$"#, in: value)
        let formats: [String]
        if value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { formats = ["yyyy-MM-dd"] }
        else if !numeric.isEmpty {
            let parts = value.split(whereSeparator: { $0 == "/" || $0 == "-" }).compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            if parts[0] > 12 { formats = [value.contains("/") ? "d/M/yyyy" : "d-M-yyyy"] }
            else if parts[1] > 12 { formats = [value.contains("/") ? "M/d/yyyy" : "M-d-yyyy"] }
            else if parts[0] == parts[1] { formats = [value.contains("/") ? "d/M/yyyy" : "d-M-yyyy"] }
            else { return nil }
        } else {
            guard value.range(of: #"^(?:\d{1,2}\s+[\p{L}]+\s+\d{4}|[\p{L}]+\s+\d{1,2},?\s+\d{4})$"#, options: .regularExpression) != nil else { return nil }
            formats = ["d MMMM yyyy","d MMM yyyy","MMMM d, yyyy","MMM d, yyyy","MMMM d yyyy","MMM d yyyy"]
        }
        for format in formats {
            let parser = DateFormatter(); parser.locale = Locale(identifier: "en_US_POSIX")
            parser.calendar = Calendar(identifier: .gregorian); parser.timeZone = .current
            parser.dateFormat = format; parser.isLenient = false
            if let parsed = parser.date(from: value), parsed <= now,
               parser.calendar.component(.year, from: parsed) >= 1900 { return parsed }
        }
        return nil
    }
}
