import PDFKit
import SwiftUI

struct PageComparisonScreen: View {
    let original: URL
    let copy: URL
    let name: String
    let pages: Int
    @Binding var page: Int

    @Environment(\.dismiss) private var dismiss
    @State private var comparison: Comparison?
    @State private var unavailablePage: Int?

    private struct Comparison: Sendable {
        let page: Int
        let original: UIImage
        let copy: UIImage
        let text: String
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.t("preview.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(name).font(.subheadline).foregroundStyle(Theme.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    ToolButton(title: L.t("common.done"), icon: "checkmark", id: "close-page-comparison") { dismiss() }
                }
                HStack {
                    pageButton("chevron.left", "preview.previous", id: "compare-prev") { page -= 1 }
                        .disabled(page == 0)
                    Spacer()
                    Text(L.f("preview.page", page + 1, pages)).font(.subheadline.monospacedDigit())
                        .accessibilityIdentifier("compare-page-number")
                    Spacer()
                    pageButton("chevron.right", "preview.next", id: "compare-next") { page += 1 }
                        .disabled(page + 1 >= pages)
                }
                .padding(.horizontal, 4).surface(Color.white)

                if let comparison, comparison.page == page {
                    HStack(alignment: .top, spacing: 10) {
                        pageCard(comparison.original, title: "preview.original", id: "compare-original-page",
                                 fill: Theme.blue, ink: Theme.blueInk)
                        pageCard(comparison.copy, title: "preview.copy", id: "compare-copy-page",
                                 fill: Theme.sage, ink: Theme.sageInk)
                    }
                    if !comparison.text.isEmpty { textCard(comparison.text) }
                } else if unavailablePage == page {
                    Label(L.t("issue.unreadable"), systemImage: "exclamationmark.circle")
                        .foregroundStyle(Theme.apricotInk)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.screen.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .tint(Theme.wine)
        .task(id: page) { [page] in await loadPage(page) }
    }

    private func loadPage(_ requestedPage: Int) async {
        unavailablePage = nil
        let worker = Task.detached(priority: .userInitiated) { [original, copy] in
            try Self.renderPage(requestedPage, original: original, copy: copy)
        }
        let result = await withTaskCancellationHandler {
            await worker.result
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, requestedPage == page else { return }
        switch result {
        case .success(let rendered): comparison = rendered
        case .failure: unavailablePage = requestedPage
        }
    }

    private nonisolated static func renderPage(_ page: Int, original: URL, copy: URL) throws -> Comparison {
        try Task.checkCancellation()
        guard let originalDocument = PDFDocument(url: original), let copyDocument = PDFDocument(url: copy),
              let originalPage = originalDocument.page(at: page), let copyPage = copyDocument.page(at: page) else {
            throw Issue.unreadable
        }
        let size = CGSize(width: 600, height: 780)
        let originalImage = originalPage.thumbnail(of: size, for: .cropBox)
        try Task.checkCancellation()
        let copyImage = copyPage.thumbnail(of: size, for: .cropBox)
        try Task.checkCancellation()
        let text = (copyPage.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let prefix = text.prefix(210)
        let wordEnd = prefix.suffix(20).lastIndex(of: " ")
        let excerpt = text.count > prefix.count ? String(prefix[..<(wordEnd ?? prefix.endIndex)]) + "…" : text
        return Comparison(page: page, original: originalImage, copy: copyImage, text: excerpt)
    }

    private func pageButton(_ icon: String, _ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L.t(title))
        .accessibilityIdentifier(id)
    }

    private func pageCard(_ thumbnail: UIImage, title: String, id: String, fill: Color, ink: Color) -> some View {
        VStack(spacing: 8) {
            Text(L.t(title)).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(fill, in: RoundedRectangle(cornerRadius: 9))
            GeometryReader { area in
                Image(uiImage: thumbnail).resizable().scaledToFit()
                    .frame(width: area.size.width, height: area.size.height)
                    .accessibilityLabel(L.t(title))
                    .accessibilityIdentifier(id)
            }
            .frame(height: 248)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .surface(Color.white)
    }

    private func textCard(_ excerpt: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L.t("preview.selectableCopy"), systemImage: "text.cursor")
                .font(.headline).foregroundStyle(Theme.sageInk)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: excerpt)
                .font(.body)
                .textSelection(.enabled)
                .accessibilityLabel(Text(verbatim: excerpt))
                .accessibilityIdentifier("compare-copy-text")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(Theme.sage)
    }
}
