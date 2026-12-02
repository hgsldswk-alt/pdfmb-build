import CoreImage.CIFilterBuiltins
import SwiftUI

struct SettingsScreen: View {
    @ObservedObject var model: AppModel
    let shareRule: (Int) -> Void
    let share: ([Any]) -> Void
    @State private var confirmingClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack {
                Text(L.t("settings.title")).font(.title2.bold())
                Spacer()
                ToolButton(title: L.t("common.done"), icon: "checkmark", id: "settings-done") { model.screen = .home }
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(L.f("home.perFile", Limit.label(model.selectedLimit, exact: true))).font(.headline)
                Text(L.t("settings.units")).font(.subheadline)
                Text(L.t("settings.naming")).font(.caption).foregroundStyle(Theme.muted)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16).surface(Color.white)
            ActionButton(title: L.t("share.title"), icon: "square.and.arrow.up", id: "settings-share-rule") {
                shareRule(model.selectedLimit)
            }
            ActionButton(title: L.t("rules.import"), icon: "square.and.arrow.down", id: "import-rule", secondary: true) {
                model.screen = .ruleImport
            }
            ForEach(model.index.ledger.visibleMilestones, id: \.self) { bytes in
                VStack(alignment: .leading, spacing: 8) {
                    Heading(title: L.f("milestone.saved", milestoneSize(bytes)))
                    ActionButton(title: L.t("milestone.share"), icon: "square.and.arrow.up",
                                 id: "milestone-share-\(bytes)") { model.screen = .milestone(bytes) }
                    ToolButton(title: L.t("common.dismiss"), icon: "xmark", id: "milestone-dismiss-\(bytes)") {
                        model.dismissMilestone(bytes)
                    }
                }.padding(16).surface(Theme.sage)
            }
            VStack(alignment: .leading, spacing: 7) {
                Heading(title: L.t("settings.privacyTitle"))
                Text(L.t("settings.privacy")).font(.subheadline)
            }.padding(16).surface(Color.white)
            if let store = StoreLink.url {
                ActionButton(title: L.t("settings.shareApp"), icon: "square.and.arrow.up", id: "share-app", secondary: true) {
                    share([store])
                }
            }
            if !model.index.recent.isEmpty {
                ActionButton(title: L.t("settings.clear"), icon: "trash", id: "clear-history", secondary: true) {
                    confirmingClear = true
                }
                if confirmingClear {
                    Text(L.t("settings.clearNote")).font(.subheadline)
                    HStack {
                        ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "clear-cancel", secondary: true) {
                            confirmingClear = false
                        }
                        ActionButton(title: L.t("common.confirm"), icon: "trash", id: "clear-confirm") {
                            model.clearHistory()
                            confirmingClear = false
                        }
                    }
                }
            }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            let feedbackAddress: URLComponents? = {
                var components = URLComponents(string: "mailto:2522855586@qq.com")
                components?.queryItems = [URLQueryItem(name: "subject", value: "PDF Compression \(version) Feedback")]
                return components
            }()
            if let feedbackAddress, let feedbackURL = feedbackAddress.url {
                let email = feedbackAddress.path
                Link(destination: feedbackURL) {
                    HStack(spacing: 10) {
                        Image(systemName: "envelope").accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L.t("settings.feedback")).font(.subheadline.weight(.semibold))
                            Text(email).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.feedback")
                .padding(.horizontal, 16).surface(Color.white)
            }
        }
    }
}

struct CustomScreen: View {
    @ObservedObject var model: AppModel
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L.t("home.custom")).font(.title2.bold())
            Text(L.t("limit.range")).font(.subheadline).foregroundStyle(Theme.muted)
            TextField(L.t("limit.field"), text: $input)
                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                .frame(minHeight: 44)
                .accessibilityIdentifier("custom-limit-input")
            ActionButton(title: L.t("common.apply"), icon: "checkmark", id: "apply-custom") {
                if let bytes = Limit.parse(input) { model.apply(bytes) } else { model.issue = .invalidLimit }
            }
            ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "cancel-custom", secondary: true) {
                model.issue = nil
                model.screen = .home
            }
        }
        .padding(16).surface(Color.white)
        .onAppear {
            if !Limit.presets.contains(model.selectedLimit) { input = Limit.input(model.selectedLimit) }
        }
    }
}

struct RuleImportScreen: View {
    @ObservedObject var model: AppModel
    let browse: () -> Void
    @State private var token = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L.t("rules.import")).font(.title2.bold())
            TextField(L.t("rules.placeholder"), text: $token)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .frame(minHeight: 44)
                .accessibilityIdentifier("rule-token-input")
            PasteButton(payloadType: String.self) { pasted in
                if let item = pasted.first {
                    token = String(item.prefix(65))
                    model.previewRule(token)
                }
            }
            .accessibilityIdentifier("paste-rule")
            ActionButton(title: L.t("rules.preview"), icon: "eye", id: "preview-rule") {
                model.previewRule(token)
            }
            ActionButton(title: L.t("rules.browse"), icon: "folder", id: "browse-rule", secondary: true, action: browse)
            ActionButton(title: L.t("common.back"), icon: "chevron.backward", id: "import-back", secondary: true) {
                model.issue = nil
                model.screen = .settings
            }
        }
        .padding(16).surface(Color.white)
    }
}

struct RulePreviewScreen: View {
    @ObservedObject var model: AppModel
    let bytes: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L.t("rules.preview")).font(.title2.bold())
            Text(L.f("home.perFile", Limit.label(bytes, exact: true))).font(.title3.weight(.semibold))
                .accessibilityIdentifier("rule-preview-value")
            Text(L.t("rules.explain")).font(.subheadline).foregroundStyle(Theme.muted)
            ActionButton(title: L.t("common.apply"), icon: "checkmark", id: "apply-rule") { model.apply(bytes) }
            ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "cancel-rule", secondary: true) {
                model.screen = .home
            }
        }
        .padding(16)
        .surface(Color.white)
    }
}

enum StoreLink {
    static var url: URL? {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String,
              key.first != "0", (1...20).contains(key.utf8.count),
              key.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(key)")
    }

    static func qr(_ url: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let scaled = code.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let bounds = scaled.extent.insetBy(dx: -48, dy: -48)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: bounds)
        guard let cg = CIContext().createCGImage(scaled.composited(over: white), from: bounds) else { return nil }
        return UIImage(cgImage: cg)
    }
}

func milestoneSize(_ bytes: Int) -> String {
    bytes == 1_000_000_000 ? "1 GB" : Limit.label(bytes)
}

struct RuleShareScreen: View {
    let bytes: Int
    let testCard: Bool
    let milestone: Bool
    let output: ([Any]) -> Void
    let close: () -> Void
    @State private var copied = false
    @State private var shareError = false
    @State private var qr: UIImage?

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(L.t(milestone ? "milestone.share" : "share.title")).font(.title2.bold())
                Spacer(minLength: 4)
                ToolButton(title: L.t("common.done"), icon: "checkmark", id: "share-done", action: close)
            }
            if qr != nil || testCard {
                GeometryReader { proxy in
                    card
                        .scaleEffect(proxy.size.width / 300, anchor: .topLeading)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .frame(maxWidth: 300)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("rule-card")
            }
            if qr != nil {
                ActionButton(title: L.t("share.card"), icon: "square.and.arrow.up", id: "share-card", action: shareCard)
            }
            if milestone {
                Text(L.f("milestone.saved", milestoneSize(bytes))).font(.headline)
                if qr == nil {
                    ActionButton(title: L.t("milestone.share"), icon: "square.and.arrow.up", id: "share-milestone-text") {
                        output([caption])
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ActionButton(title: L.t(copied ? "share.copied" : "share.copy"), icon: "doc.on.doc",
                                 id: "copy-rule", secondary: true) {
                        UIPasteboard.general.string = token
                        copied = true
                    }
                    ActionButton(title: L.t("share.file"), icon: "doc", id: "share-rule-file",
                                 secondary: true, action: shareRuleFile)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(L.t("share.token")).font(.caption)
                            Spacer(minLength: 8)
                            tokenLabel
                        }
                        VStack(alignment: .leading) {
                            Text(L.t("share.token")).font(.caption)
                            tokenLabel
                        }
                    }
                    Text(L.t("rules.explain")).font(.caption).foregroundStyle(Theme.muted)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(13).surface(Color.white)
            }
            if shareError { Text(Issue.writeFailed.message).font(.caption).foregroundStyle(Theme.deepWine) }
        }
        .task { if let url = StoreLink.url { qr = StoreLink.qr(url) } }
    }

    private var token: String { Rule.encode(bytes) }
    private var tokenLabel: some View {
        Text(token).font(.callout.monospaced().weight(.semibold)).foregroundStyle(Theme.deepWine)
            .textSelection(.enabled)
    }
    private var caption: String {
        let text = milestone ? L.f("milestone.saved", milestoneSize(bytes)) : L.f("share.caption", Limit.label(bytes, exact: true))
        return text + "\n" + L.t("share.tags") + (milestone ? "" : "\n" + token)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("home.title")).font(.subheadline.bold()).foregroundStyle(Theme.deepWine)
            Image("BookPress").resizable().scaledToFit().frame(width: 165, height: 103)
                .frame(maxWidth: .infinity).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(milestone ? milestoneSize(bytes) : "≤ " + Limit.label(bytes, exact: true))
                    .font(.system(size: 43, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.44).lineLimit(1).foregroundStyle(Theme.deepWine)
                Text(L.t(milestone ? "milestone.subtitle" : "share.subtitle"))
                    .font(.subheadline).multilineTextAlignment(.center)
                    .foregroundStyle(Theme.muted)
            }.frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            Divider()
            HStack {
                Text(L.t("share.tags").replacingOccurrences(of: " #", with: "\n#"))
                    .font(.caption.weight(.bold)).foregroundStyle(Theme.deepWine)
                Spacer()
                if let qr {
                    Image(uiImage: qr).interpolation(.none).resizable().frame(width: 72, height: 72)
                        .accessibilityLabel(L.t("share.qr"))
                }
            }
        }
        .padding(18)
        .frame(width: 300, height: 400)
        .foregroundStyle(Theme.ink)
        .background(LinearGradient(colors: [Theme.color(0xFFFAF1), Theme.cream], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(LinearGradient(colors: [Theme.wine, Theme.color(0xE2B0A9), Theme.apricot],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
        }
    }

    @MainActor private func shareCard() {
        let renderer = ImageRenderer(content: card.background(Theme.cream).environment(\.dynamicTypeSize, .large))
        renderer.scale = 3.6
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else { shareError = true; return }
        do { output([try write(data, named: "PDFMB.png"), caption]) } catch { shareError = true }
    }

    private func shareRuleFile() {
        do { output([try write(Data(token.utf8), named: "PDFMB.pdfmbrule"), caption]) } catch { shareError = true }
    }

    private func write(_ data: Data, named name: String) throws -> URL {
        let folder = Self.shareDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        do { try data.write(to: url, options: .atomic) }
        catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return url
    }

    static var shareDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PDFMBShare", isDirectory: true)
    }
}
