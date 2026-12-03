import UIKit

enum SeedPDFSamples {
    case application, sitePlan, fieldNotes, checklist

    private struct Page {
        let title: String
        let paragraph: String
        let detail: String
        let caption: String

        init(_ title: String, _ paragraph: String, _ detail: String, _ caption: String = "") {
            self.title = title
            self.paragraph = paragraph
            self.detail = detail
            self.caption = caption
        }
    }

    private var name: String {
        switch self {
        case .application: "Application.pdf"
        case .sitePlan: "Site-plan.pdf"
        case .fieldNotes: "Field-notes.pdf"
        case .checklist: "Checklist.pdf"
        }
    }

    private var photoWidth: Int? {
        switch self {
        case .application: 1_700
        case .sitePlan: 1_475
        case .fieldNotes: 1_900
        case .checklist: nil
        }
    }

    private var pages: [Page] {
        switch self {
        case .application: [
            Page("Site access application",
                 "Please approve access to the north survey trail for a two-person field visit. We will use the marked access route and leave the site undisturbed.",
                 "Permit PA-2048  /  Avery Morgan  /  18 October 2026", "01  North survey trail · View from the west bank"),
            Page("Visit schedule",
                 "Our team will arrive at the west gate at 08:30 and check out by 15:30. We will carry radios and report any change to the route before departure.",
                 "Requested visit  /  22 October 2026  /  08:30–15:30", "02  West gate approach · Shoreline reference"),
            Page("Applicant declaration",
                 "I confirm that the visit is limited to visual survey work. No samples will be collected, and the reserve office will receive a copy of the field notes.",
                 "Submitted by Avery Morgan  /  18 October 2026", "03  View across the reserve · Survey boundary")
        ]
        case .sitePlan: [
            Page("Site access plan", "Start from the west gate and follow the signed shoreline trail to the first observation point. Keep all equipment on the marked path.",
                 "Plan SP-2048  /  Route A  /  West gate", "01  West bank · Access route reference"),
            Page("Observation points", "The second stop is on the gravel turnout above the lake. Use the existing turnout to record conditions and keep the trail clear.",
                 "Observation point B  /  Gravel turnout", "02  View from the turnout · Looking north")
        ]
        case .fieldNotes: [
            Page("Field notes", "The shoreline was clear at the west gate. The team checked trail markers and photographed the tree line from the designated observation point.",
                 "Field log FN-2048  /  Morning survey", "01  Tree line and lake level · Field record"),
            Page("Site observations", "Light wind moved across the lake after midday. No damage was found at either trail marker, and access remained open until checkout.",
                 "Field log FN-2048  /  Afternoon survey", "02  Lake surface and weather · Field record")
        ]
        case .checklist: [
            Page("Submission checklist", "Include the completed application, a contact number, and the expected arrival and departure times for each member of the visiting team.",
                 "Permit PA-2048  /  Required documents"),
            Page("Before submitting", "Confirm that all pages are legible and that the signed declaration is included. Keep a copy for the team on the day of the visit.",
                 "Permit PA-2048  /  Final review")
        ]
        }
    }

    func write(in folder: URL, suffix: String? = nil) throws -> URL {
        try Task.checkCancellation()
        let filename = suffix.map { "\((name as NSString).deletingPathExtension)-\($0).pdf" } ?? name
        let url = folder.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let pages = self.pages
        var pictures: [UIImage] = []
        if let photoWidth {
            guard let photo = UIImage(named: "SeedLandscape")?.cgImage else { throw Issue.writeFailed }
            let salt = name.utf8.reduce(0) { $0 + Int($1) }
            for index in pages.indices {
                try Task.checkCancellation()
                guard let picture = makePhoto(photo, width: photoWidth, salt: salt + index) else { throw Issue.writeFailed }
                pictures.append(picture)
            }
        }
        let paper = CGRect(x: 0, y: 0, width: 430, height: 570)
        let ink = UIColor(red: 0.10, green: 0.19, blue: 0.21, alpha: 1)
        let muted = UIColor(red: 0.26, green: 0.35, blue: 0.37, alpha: 1)
        let green = UIColor(red: 0.16, green: 0.31, blue: 0.28, alpha: 1)
        let data = UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            for (index, page) in pages.enumerated() {
                context.beginPage()
                let graphics = context.cgContext
                graphics.setFillColor(green.cgColor)
                graphics.fill(CGRect(x: 0, y: 0, width: paper.width, height: 7))
                draw("PINECREST RESERVE  /  PERMIT OFFICE", at: 28, size: 10, weight: .semibold, color: green)
                draw(page.title, at: 49, size: 26, weight: .bold, color: ink)
                draw(page.paragraph, at: 91, size: 13, height: 56, color: ink)
                graphics.setFillColor(UIColor(red: 0.91, green: 0.94, blue: 0.92, alpha: 1).cgColor)
                graphics.fill(CGRect(x: 24, y: 155, width: 382, height: 31))
                draw(page.detail, at: 164, size: 11, weight: .medium, color: green, left: 34)
                if pictures.indices.contains(index) {
                    pictures[index].draw(in: CGRect(x: 24, y: 202, width: 382, height: 263))
                    draw(page.caption, at: 475, size: 10, color: muted)
                }
                graphics.setFillColor(UIColor(white: 0.88, alpha: 1).cgColor)
                graphics.fill(CGRect(x: 24, y: 515, width: 382, height: 1))
                draw("Pinecrest Reserve  /  \(index + 1) of \(pages.count)", at: 530, size: 10, color: muted)
            }
        }
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
        return url
    }

    private func draw(_ text: String, at y: CGFloat, size: CGFloat, height: CGFloat = 38,
                      weight: UIFont.Weight = .regular, color: UIColor, left: CGFloat = 24) {
        (text as NSString).draw(with: CGRect(x: left, y: y, width: 406 - left, height: height),
                                options: .usesLineFragmentOrigin,
                                attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color],
                                context: nil)
    }

    private func makePhoto(_ photo: CGImage, width: Int, salt: Int) -> UIImage? {
        let height = width * photo.height / photo.width
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let zoom = 1 + CGFloat(salt % 4) * 0.045
        let x = CGFloat(width) * (1 - zoom) * CGFloat(2 + salt % 5) / 8
        let y = CGFloat(height) * (1 - zoom) / 2
        context.interpolationQuality = .high
        context.draw(photo, in: CGRect(x: x, y: y, width: CGFloat(width) * zoom, height: CGFloat(height) * zoom))

        var random = UInt64(271_828 + salt * 1_171)
        for pixel in 0..<(width * height) {
            random = random &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            let offset = pixel * 4
            let luminance = Int((random >> 58) & 31) - 16
            let chroma = Int((random >> 53) & 7) - 3
            bytes[offset] = UInt8(clamping: Int(bytes[offset]) + luminance + chroma)
            bytes[offset + 1] = UInt8(clamping: Int(bytes[offset + 1]) + luminance)
            bytes[offset + 2] = UInt8(clamping: Int(bytes[offset + 2]) + luminance - chroma)
        }
        return context.makeImage().map { UIImage(cgImage: $0) }
    }
}
