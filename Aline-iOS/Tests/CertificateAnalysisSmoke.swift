import Foundation
import CoreGraphics
import CoreText
import PDFKit
import ImageIO

@main
struct CertificateAnalysisSmoke {
    static func main() async throws {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let text = """
        CERTIFICATE OF COMPLETION
        Awarded to Jane Example
        Course: Practical Database Design
        Issuer: Example University
        Date of Issue: 19 December 2026
        Expires: 19 December 2029
        Credential URL: https://example.test/verify/fixture-123
        """
        let found = CertificateAnalysis.parse(text, now: now)
        precondition(found.title == "Practical Database Design")
        precondition(found.issuer == "Example University")
        precondition(found.date == CertificateAnalysis.parseDate("2026-12-19", now: now))
        precondition(found.credentialURL == "https://example.test/verify/fixture-123")
        let noIssue = CertificateAnalysis.parse("Certificate\nTitle: Swift Basics\nExpiry date: 19 December 2029", now: now)
        precondition(noIssue.date == nil)
        precondition(CertificateAnalysis.parse("Certificate\nTitle: Swift Basics\nIssued on: 03/04/2025", now: now).date == nil)
        precondition(CertificateAnalysis.parse("Certificate\nTitle: Swift\nIssued on: 03/04/2025\nDate of issue: 19 December 2026", now: now).date == nil)
        precondition(CertificateAnalysis.parseDate("Feb 2025", now: now) == nil)
        precondition(CertificateAnalysis.parseDate("2025", now: now) == nil)
        precondition(CertificateAnalysis.parseDate("31 February 2025", now: now) == nil)
        precondition(CertificateAnalysis.parseDate("19 December 2099", now: now) == nil)
        precondition(CertificateAnalysis.parseDate("12/19/2025", now: now) != nil)
        precondition(CertificateAnalysis.parseDate("19/12/2025", now: now) != nil)
        precondition(CertificateAnalysis.parse("Education\nExperience\nCertificates\nCourse: Python\nIssuer: University", now: now).isEmpty)
        precondition(CertificateAnalysis.parse("Certificate\nTitle: A\nTitle: B\nIssuer: Same", now: now).isEmpty)
        precondition(CertificateAnalysis.parse("Certificate of Completion\nCourse: A\nCertificate of Completion\nCourse: B", now: now).isEmpty)
        precondition(CertificateAnalysis.parse("Certificate\nTitle: Swift\nIssuer: One\nIssuer: Two", now: now).issuer == nil)
        precondition(CertificateAnalysis.parse("Certificate\nTitle: Swift\nhttps://example.test/home", now: now).credentialURL == nil)
        precondition(CertificateAnalysis.parse("Certificate\nTitle: Swift\nVerify: javascript:alert(1)", now: now).credentialURL == nil)
        let course = CertificateAnalysis.parse("Certificate\nhas successfully completed\nMachine Learning\nan online non-credit course authorized by Example University and offered through Example Learning", now: now)
        precondition(course.title == "Machine Learning" && course.issuer == "Example University")
        let split = CertificateAnalysis.parse("Certificate\nCourse:\nSwift Foundations\nIssuer:\nExample University\nDate of issue:\n19 December 2026", now: now)
        precondition(split.title == "Swift Foundations" && split.issuer == "Example University" && split.date != nil)
        let wrapped = CertificateAnalysis.parse("Certificate\nhas successfully completed the course\nSwift Foundations", now: now)
        precondition(wrapped.title == "Swift Foundations")
        let pdf = makePDF(text)
        let extracted = try CertificateAnalysis.extract(data: pdf, contentType: "application/pdf", now: now)
        precondition(extracted == found, "Actual PDF text extraction must agree with parsed fixture facts")
        for (bytes, type) in [(Data(),"application/pdf"),(Data("broken".utf8),"application/pdf"),(Data("bad".utf8),"image/png"),(pdf,"text/plain")] {
            do { _ = try CertificateAnalysis.extract(data: bytes, contentType: type); preconditionFailure("Invalid document accepted") }
            catch is CertificateAnalysis.ReadError { }
        }
        do { _ = try CertificateAnalysis.extract(data: Data(repeating: 0, count: 8*1024*1024+1), contentType: "application/pdf"); preconditionFailure() }
        catch CertificateAnalysis.ReadError.tooLarge { }
        do { _ = try CertificateAnalysis.extract(data: makePDF(text, pages: 6), contentType: "application/pdf"); preconditionFailure() }
        catch CertificateAnalysis.ReadError.tooManyPages { }
        let cancelled = Task.detached { () throws -> CertificateAnalysis.Details in
            withUnsafeCurrentTask { $0?.cancel() }
            return try CertificateAnalysis.extract(data: pdf, contentType: "application/pdf")
        }
        do { _ = try await cancelled.value; preconditionFailure() } catch is CancellationError { }
        let bitmap = CGContext(data:nil,width:1800,height:1100,bitsPerComponent:8,bytesPerRow:7200,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(gray:1,alpha:1));bitmap.fill(CGRect(x:0,y:0,width:1800,height:1100))
        for (index,value) in ["CERTIFICATE OF COMPLETION","Course: Swift Foundations","Issuer: Example University","Issued on: 19 December 2026"].enumerated() {
            let font = CTFontCreateWithName("Helvetica" as CFString,38,nil)
            let attributes:[NSAttributedString.Key:Any] = [NSAttributedString.Key(kCTFontAttributeName as String):font,NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0,alpha:1)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:value,attributes:attributes))
            bitmap.textPosition=CGPoint(x:60,y:950-index*100);CTLineDraw(line,bitmap)
        }
        let png=NSMutableData();let destination=CGImageDestinationCreateWithData(png,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(destination,bitmap.makeImage()!,nil);precondition(CGImageDestinationFinalize(destination))
        do {
            let scanned = try CertificateAnalysis.extract(data:png as Data,contentType:"image/png",now:now)
            precondition(scanned.title == "Swift Foundations" && scanned.issuer == "Example University" && scanned.date != nil)
            print("Actual certificate image OCR passed.")
        } catch CertificateAnalysis.ReadError.recognitionUnavailable {
            print("SKIP actual certificate image OCR: Vision unavailable in this command-line session; device test remains required.")
        }
        print("Certificate analysis passed: actual text PDF, title/issuer/issue-date/credential URL, ambiguous/expiry/partial/future dates, conflicting facts, resume/bundle rejection, malformed/oversize documents and cancellation. No personal files or network used.")
    }
    static func makePDF(_ text: String, pages: Int = 1) -> Data {
        let data = NSMutableData(); var box = CGRect(x:0,y:0,width:612,height:792)
        let context = CGContext(consumer: CGDataConsumer(data:data)!, mediaBox:&box,nil)!
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
            for (index, value) in text.components(separatedBy: .newlines).enumerated() {
                let attributes: [NSAttributedString.Key:Any] = [NSAttributedString.Key(kCTFontAttributeName as String):font]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string:value,attributes:attributes))
                context.textPosition = CGPoint(x:40,y:740-index*24);CTLineDraw(line,context)
            }
            context.endPDFPage()
        }
        context.closePDF(); return data as Data
    }
}
