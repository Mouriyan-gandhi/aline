import Foundation
import SwiftUI
import PDFKit
#if canImport(AppKit)
import AppKit
#endif

@main
struct ResumePDFExportSmoke {
    @MainActor
    static func main() throws {
        let pages = ["First resume page", "Second resume page"].map { heading in
            AnyView(VStack(alignment: .leading, spacing: 12) {
                Text(heading).font(.system(size: 22, weight: .bold)).foregroundStyle(.black)
                Text("Actual PDF export regression test").font(.system(size: 14)).foregroundStyle(.black)
                Spacer()
            }.padding(24).frame(width: 400, height: 565.68).background(.white))
        }
        let bytes = try ResumePDFExporter.render(pages: pages, layoutSize: CGSize(width: 400, height: 565.68))
        guard let pdf = PDFDocument(data: bytes) else { fatalError("No readable PDF produced") }
        precondition(pdf.pageCount == 2)
        precondition(pdf.page(at: 0)?.string?.contains("First resume page") == true)
        precondition(pdf.page(at: 1)?.string?.contains("Second resume page") == true)
        precondition(abs((pdf.page(at: 0)?.bounds(for: .mediaBox).width ?? 0) - 595.28) < 1)
        if let path = ProcessInfo.processInfo.environment["ALINE_PDF_TEST_OUTPUT"] {
            try bytes.write(to: URL(fileURLWithPath: path))
            #if canImport(AppKit)
            if let page = pdf.page(at: 0), let tiff = page.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox).tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: path + ".png"))
            }
            #endif
        }
        do { _ = try ResumePDFExporter.render(pages: [], layoutSize: .zero); fatalError("Empty export accepted") }
        catch ResumePDFExporter.ExportError.unavailable { }
        let vm = ResumeViewModel()
        let before = vm.successFeedback
        vm.beginPDFExport()
        precondition(vm.isDownloadingPDF && !vm.hasDownloadedPDF)
        vm.finishPDFExport(saved: false)
        precondition(!vm.isDownloadingPDF && !vm.hasDownloadedPDF && !vm.showDownloadConfirmation && vm.successFeedback == before)
        vm.beginPDFExport()
        vm.finishPDFExport(saved: true)
        precondition(vm.hasDownloadedPDF && vm.showDownloadConfirmation && vm.successFeedback == before + 1)
        print("PDF export smoke passed: two readable A4 pages, retained text, and success only after confirmed save.")
    }
}
