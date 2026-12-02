import CoreGraphics
import Foundation

final class ImagePDFWriter {
    private let file: FileHandle
    private var offsets: [UInt64] = [0]
    private var nextPage = 3
    private let locale = Locale(identifier: "en_US_POSIX")

    init(url: URL, pages: Int) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Issue.writeFailed }
        file = try FileHandle(forWritingTo: url)
        try write("%PDF-1.4\n%")
        try file.write(contentsOf: Data([0xE2, 0xE3, 0xCF, 0xD3, 0x0A]))
        try object("<< /Type /Catalog /Pages 2 0 R >>")
        let kids = (0..<pages).map { "\(3 + 3 * $0) 0 R" }.joined(separator: " ")
        try object("<< /Type /Pages /Count \(pages) /Kids [\(kids)] >>")
    }

    deinit { try? file.close() }

    var byteCount: Int { get throws { Int(try file.offset()) } }

    func add(_ jpeg: Data, pixelsWide: Int, pixelsHigh: Int, page: CGPDFPage,
             inverse: CGAffineTransform, preservePageBoxes: Bool = false) throws {
        let media = coordinates(page.getBoxRect(.mediaBox))
        let crop = coordinates(page.getBoxRect(.cropBox))
        let matrix = [inverse.a * CGFloat(pixelsWide), inverse.b * CGFloat(pixelsWide),
                      inverse.c * CGFloat(pixelsHigh), inverse.d * CGFloat(pixelsHigh), inverse.tx, inverse.ty]
            .map { self.number($0) }.joined(separator: " ")
        let contents = "q \(matrix) cm /Im0 Do Q\n"
        let extraBoxes = preservePageBoxes
            ? "/BleedBox [\(coordinates(page.getBoxRect(.bleedBox)))] /TrimBox [\(coordinates(page.getBoxRect(.trimBox)))] /ArtBox [\(coordinates(page.getBoxRect(.artBox)))]"
            : ""
        try object("""
            << /Type /Page /Parent 2 0 R /MediaBox [\(media)] /CropBox [\(crop)] /Rotate \(page.rotationAngle)
            \(extraBoxes)
            /Resources << /XObject << /Im0 \(nextPage + 2) 0 R >> >>
            /Contents \(nextPage + 1) 0 R >>
            """)
        try object("<< /Length \(contents.utf8.count) >>\nstream\n\(contents)endstream")
        try beginObject()
        try write("""
            << /Type /XObject /Subtype /Image /Width \(pixelsWide) /Height \(pixelsHigh)
            /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length \(jpeg.count) >>
            stream

            """)
        try file.write(contentsOf: jpeg)
        try write("\nendstream\nendobj\n")
        nextPage += 3
    }

    func finish() throws -> Int {
        let start = try byteCount
        try write("xref\n0 \(offsets.count)\n0000000000 65535 f \n")
        for offset in offsets.dropFirst() {
            guard offset < 10_000_000_000 else { throw Issue.tooLarge }
            try write(String(format: "%010llu 00000 n \n", offset))
        }
        try write("trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n")
        let size = try byteCount
        try file.close()
        return size
    }

    private func number(_ value: CGFloat) -> String {
        String(format: "%.8f", locale: locale, Double(value))
    }

    private func coordinates(_ box: CGRect) -> String {
        [box.minX, box.minY, box.maxX, box.maxY].map { self.number($0) }.joined(separator: " ")
    }

    private func object(_ body: String) throws {
        try beginObject()
        try write(body + "\nendobj\n")
    }

    private func beginObject() throws {
        let number = offsets.count
        offsets.append(try file.offset())
        try write("\(number) 0 obj\n")
    }

    private func write(_ string: String) throws {
        try file.write(contentsOf: Data(string.utf8))
    }
}
