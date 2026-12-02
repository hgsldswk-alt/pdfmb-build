import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let pdfMBRule = UTType(exportedAs: "com.hgsldswk.pdfmb.rule")
}

struct PDFLinkScreen: View {
    @ObservedObject var model: AppModel
    @FocusState private var editing: Bool
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconBadge(icon: "link", fill: Theme.blue, ink: Theme.blueInk, size: 48)
            Text(L.t("import.link")).font(.title2.bold())
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("pdf-link-title")
            Text(L.t("import.linkHint")).font(.subheadline).foregroundStyle(Theme.muted)
            if model.downloading {
                if let progress = model.downloadProgress {
                    if let expected = progress.expected, expected > 0 {
                        ProgressView(value: min(1, Double(progress.received) / Double(expected)))
                            .accessibilityLabel(L.t("import.downloading"))
                    } else {
                        ProgressView().accessibilityLabel(L.t("import.downloading"))
                    }
                    Text(L.f("import.received", progress.received.formatted()))
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                } else {
                    ProgressView().accessibilityLabel(L.t("import.downloading"))
                }
                Text(L.t(model.downloadStopping ? "work.stopping" : "import.downloading"))
                    .font(.subheadline).accessibilityIdentifier("link-progress")
                ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "link-cancel", secondary: true) {
                    self.model.cancelDownload()
                }.disabled(model.downloadStopping)
            } else {
                TextField(L.t("import.address"), text: $model.linkText, prompt: Text(L.t("import.placeholder")))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .submitLabel(.go)
                    .onSubmit(download)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .background(Theme.screen, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("pdf-link-input")
                PasteButton(payloadType: String.self) { values in
                    if let value = values.first { self.model.linkText = value }
                }
                .accessibilityLabel(L.t("import.link"))
                .accessibilityIdentifier("paste-pdf-link")
                ActionButton(title: L.t("import.download"), icon: "arrow.down.to.line", id: "download-pdf-link", action: download)
                    .disabled(model.linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if model.issue == .linkWebPage {
                    ActionButton(title: L.t("import.files"), icon: "folder", id: "link-fallback-files", secondary: true, action: choose)
                }
                ActionButton(title: L.t("common.back"), icon: "chevron.backward", id: "link-back", secondary: true) {
                    self.model.closeLink()
                }
            }
        }
        .padding(16)
        .surface(Color.white)
    }

    private func download() {
        editing = false
        model.downloadLink()
    }
}

struct DocumentPanel: UIViewControllerRepresentable {
    enum Mode {
        case open([UTType])
        case save([URL])
    }

    let mode: Mode
    let completion: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let panel: UIDocumentPickerViewController
        switch mode {
        case .open(let types):
            panel = UIDocumentPickerViewController(forOpeningContentTypes: types)
            panel.allowsMultipleSelection = types == [.pdf]
        case .save(let urls):
            panel = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        }
        panel.delegate = context.coordinator
        return panel
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: ([URL]) -> Void
        init(_ completion: @escaping ([URL]) -> Void) { self.completion = completion }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion([]) }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(urls) }
    }
}

struct ActivityPanel: UIViewControllerRepresentable {
    let items: [Any]
    let completed: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in DispatchQueue.main.async { completed() } }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
