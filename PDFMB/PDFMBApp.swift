import OSLog
import StoreKit
import SwiftUI

@main
struct PDFMBApp: App {
    var body: some Scene {
        WindowGroup {
            MainScreen()
                .preferredColorScheme(.light)
        }
    }
}

struct MainScreen: View {
    private static let exportLog = Logger(subsystem: "com.hgsldswk.pdfmb", category: "FilesExport")

    enum Panel: Identifiable {
        case pickPDF, pickRule, save(Entry, URL), share([Any])

        var id: String {
            switch self {
            case .pickPDF: "pick-pdf"
            case .pickRule: "pick-rule"
            case .save: "save"
            case .share: "share"
            }
        }
    }

    @StateObject var model = AppModel()
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var phase
    @State private var panel: Panel?
    @State private var afterPanel: (() -> Void)?
    @State private var reviewTask: Task<Void, Never>?
    @State private var shareLimit = Limit.standard
    @State private var shareOrigin: AppModel.Screen = .settings
    @State private var temporaryShares: [URL] = []

    private var idle: Bool { model.screen == .home && panel == nil && model.issue == nil && phase == .active }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let issue = model.issue {
                    HStack(alignment: .center, spacing: 8) {
                        Label(issue.message, systemImage: "exclamationmark.circle").font(.subheadline)
                        Spacer(minLength: 0)
                        ToolButton(title: L.t("common.close"), icon: "xmark", id: "dismiss-issue") { model.issue = nil }
                    }
                    .padding(10)
                    .foregroundStyle(Theme.apricotInk)
                    .surface(Theme.apricot)
                    .accessibilityIdentifier("inline-error")
                }
                content
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .defaultScrollAnchor(.top)
        .id(model.screen)
        .foregroundStyle(Theme.ink)
        .background(Theme.screen.ignoresSafeArea())
        .tint(Theme.wine)
        .onOpenURL { model.open($0) }
        .onChange(of: idle) { _, _ in scheduleReview() }
        .onChange(of: model.reviewPending) { _, _ in scheduleReview() }
        .sheet(item: $panel, onDismiss: panelDismissed) { active in
            switch active {
            case .pickPDF:
                DocumentPanel(mode: .open([.pdf])) { urls in
                    finishPanel { model.start(urls) }
                }
            case .pickRule:
                DocumentPanel(mode: .open([.pdfMBRule])) { urls in
                    finishPanel { if let url = urls.first { model.open(url) } }
                }
            case .save(let entry, let url):
                DocumentPanel(mode: .save([url])) { urls in
                    if urls.isEmpty {
                        Self.exportLog.notice("Files export ended without a destination")
                    } else {
                        Self.exportLog.notice("Files reported a completed export")
                        model.didSave(entry)
                        let recorded = model.index.ledger.savedIDs.contains(entry.id)
                        let issue = model.issue?.rawValue ?? "none"
                        Self.exportLog.notice("Files export ledger recorded=\(recorded, privacy: .public) issue=\(issue, privacy: .public)")
                    }
                    if case .save(let activeEntry, _)? = panel, activeEntry.id == entry.id {
                        panel = nil
                    }
                }
            case .share(let items):
                ActivityPanel(items: items) { finishPanel {} }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .home:
            HomeScreen(model: model, choose: choose, link: { self.model.openLink() })
        case .working:
            WorkScreen(model: model)
        case .batch:
            BatchScreen(model: model) { present(.share($0)) }
        case .result(let id):
            if let entry = model.entry(id) {
                ResultScreen(model: model, entry: entry, choose: choose, save: save,
                             share: { present(.share($0)) }, shareRule: showRule)
            } else {
                ActionButton(title: L.t("common.home"), icon: "house", id: "home") { model.discardActive() }
            }
        case .settings:
            SettingsScreen(model: model, shareRule: showRule, share: { present(.share($0)) })
        case .shareRule:
            RuleShareScreen(bytes: shareLimit, testCard: storeScreenshots, milestone: false,
                            output: { present(.share($0)) }, close: closeShare)
        case .milestone(let bytes):
            RuleShareScreen(bytes: bytes, testCard: storeScreenshots, milestone: true,
                            output: { present(.share($0)) }, close: { model.screen = .settings })
        case .custom:
            CustomScreen(model: model)
        case .ruleImport:
            RuleImportScreen(model: model) { present(.pickRule) }
        case .rulePreview(let bytes):
            RulePreviewScreen(model: model, bytes: bytes)
        case .rasterConsent(let id):
            if let entry = model.entry(id) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L.t("raster.title")).font(.title2.bold())
                    Text(L.t("raster.warning")).font(.body)
                    ActionButton(title: L.t("raster.approve"), icon: "doc.viewfinder", id: "raster-approve") {
                        self.model.retry(entry, mode: entry.mode, raster: true)
                    }
                    ActionButton(title: L.t("common.back"), icon: "chevron.backward", id: "raster-back", secondary: true) {
                        model.screen = .result(id)
                    }
                }.padding(16).surface(Color.white)
            }
        case .qualityRetry(let id):
            if let entry = model.entry(id) {
                QualityRetryScreen(model: model, entry: entry, selection: entry.result?.quality ?? model.selectedQuality)
            }
        case .seedPicker:
            SeedPicker(model: model)
        case .pdfLink:
            PDFLinkScreen(model: model, choose: choose)
        }
    }

    private var storeScreenshots: Bool {
        model.testing && ProcessInfo.processInfo.arguments.contains("-store-shots")
    }

    private func closeShare() {
        model.screen = shareOrigin
    }

    private func showRule(_ bytes: Int) {
        shareLimit = bytes
        shareOrigin = model.screen
        model.screen = .shareRule
    }

    private func save(_ entry: Entry) {
        guard let url = model.checkExport(entry) else { return }
        Self.exportLog.notice("Presenting Files export")
        present(.save(entry, url))
    }

    private func present(_ next: Panel) {
        if case .share(let items) = next {
            temporaryShares = items.compactMap { $0 as? URL }.map { $0.deletingLastPathComponent() }
                .filter { $0.deletingLastPathComponent().standardizedFileURL == RuleShareScreen.shareDirectory.standardizedFileURL }
        }
        model.systemPresentation(true)
        panel = next
    }

    private func finishPanel(_ action: @escaping () -> Void) {
        afterPanel = action
        panel = nil
    }

    private func panelDismissed() {
        let action = afterPanel
        afterPanel = nil
        action?()
        model.systemPresentation(false)
        for folder in temporaryShares { try? FileManager.default.removeItem(at: folder) }
        temporaryShares = []
        scheduleReview()
    }

    private func choose() {
        if model.testing { model.screen = .seedPicker } else { present(.pickPDF) }
    }

    private func scheduleReview() {
        reviewTask?.cancel()
        guard idle, model.reviewPending, !model.testing else { return }
        reviewTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            guard idle, model.reviewPending else { return }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            if model.markReview(version: version) { requestReview() }
        }
    }
}
