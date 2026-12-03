import SwiftUI

struct ResultScreen: View {
    @ObservedObject var model: AppModel
    let entry: Entry
    let choose: () -> Void
    let save: (Entry) -> Void
    let share: ([Any]) -> Void
    let shareRule: (Int) -> Void

    @State private var original = false
    @State private var page = 0
    @State private var zoom = 0
    @State private var details = false
    @State private var comparing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(L.t(title)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                ToolButton(title: L.t("home.new"), icon: "plus", id: "choose-new", action: choose)
            }
            if let result = entry.result {
                summary(result)
                if let url = (original ? entry.original : entry.output) ?? entry.output ?? entry.original {
                    compare(url, pages: result.pageCount)
                }
                actions(result)
            } else if let issue = entry.issue {
                VStack(alignment: .leading, spacing: 10) {
                    Text(entry.name).font(.headline)
                    Text(entry.mode.label).font(.caption).foregroundStyle(Theme.muted)
                    Text(issue.message).foregroundStyle(Theme.muted)
                    if entry.original != nil { retryQuality }
                    ActionButton(title: L.t("home.choose"), icon: "doc.badge.plus", id: "recover-pick", action: choose)
                }.padding(15).surface(Color.white)
            }
            ActionButton(title: L.t(model.fromBatch ? "batch.title" : "common.home"), icon: "chevron.backward",
                         id: "result-back", secondary: true, action: back)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("result-screen")
        .fullScreenCover(isPresented: $comparing) {
            if let original = entry.original, let copy = entry.output, let pages = entry.result?.pageCount {
                PageComparisonScreen(original: original, copy: copy, name: entry.name, pages: pages,
                                     page: Binding(get: { page }, set: { page = $0; zoom = 0 }))
            }
        }
    }

    private var title: String {
        if let result = entry.result {
            if result.canExport { return "result.complete" }
            return result.quality == nil ? "result.over" : "quality.noCopy"
        }
        return entry.issue == .cancelled ? "result.cancelled" : "result.failed"
    }

    private func summary(_ result: PDFCompression) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let quality = result.quality {
                StatusPill(title: quality.label, icon: "slider.horizontal.3", success: result.canExport)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: quality.label))
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier(result.canExport ? "result-quality-saved" : "result-quality-no-copy")
            } else if case .targetBytes(let limit) = result.mode {
                StatusPill(title: L.f(result.fits ? "result.targetPass" : "result.targetOver", Limit.label(limit, exact: true)),
                           icon: result.fits ? "checkmark" : "exclamationmark", success: result.fits)
                    .accessibilityIdentifier(result.fits ? "result-did-fit" : "result-did-not-fit")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if result.quality == nil || result.canExport {
                    Text(Limit.label(result.inputBytes)).foregroundStyle(Theme.muted)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.muted).accessibilityHidden(true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Limit.number(result.outputBytes))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("MB").font(.system(.subheadline, design: .rounded, weight: .bold))
                }
                .foregroundStyle(Theme.deepWine)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
            Text(L.f("result.metrics", result.savedPercent, result.pageCount))
                .font(.subheadline).foregroundStyle(Theme.muted)
            Text(content(result)).font(.caption).foregroundStyle(Theme.muted)
            if result.quality != nil, result.unchanged {
                Text(L.f("quality.originalBytes", result.inputBytes.formatted())).font(.caption)
                Text(L.t("quality.noCopyNote")).font(.caption).foregroundStyle(Theme.muted)
            } else if result.quality != nil {
                Text(L.f("quality.exactBytes", result.inputBytes.formatted(), result.outputBytes.formatted()))
                    .font(.caption).foregroundStyle(Theme.muted).accessibilityIdentifier("result-exact")
            } else if result.unchanged {
                Text(L.t(result.fits ? "result.already" : "issue.noImprovement")).font(.caption)
            }
            if result.quality == nil, !result.fits {
                Text(L.f("result.excess", result.excessBytes.formatted()))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.apricotInk)
            }
            if result.quality == nil {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { details.toggle() }
                } label: {
                    Label(L.t("result.details"), systemImage: details ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("result-details")
                if details {
                    Text(L.f("result.exact", result.outputBytes.formatted())).font(.caption2).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("result-exact")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .surface(Color.white)
    }

    private func content(_ result: PDFCompression) -> String {
        switch result.content {
        case .text: L.t("result.text")
        case .scan: L.t("result.scan")
        case .raster: L.t("result.raster")
        }
    }

    private func compare(_ url: URL, pages: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L.t(entry.output == nil ? "preview.original" : "preview.inlineTitle"))
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Text(entry.name).font(.caption).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if entry.original != nil, entry.output != nil {
                    ToolButton(title: L.t("preview.compare"), icon: "rectangle.split.2x1",
                               id: "open-page-comparison") { comparing = true }
                }
            }
            VStack(spacing: 0) {
                if entry.original != nil, entry.output != nil {
                    HStack(spacing: 4) {
                        modeButton("preview.original", id: "show-original", source: true)
                        modeButton("preview.copy", id: "show-copy", source: false)
                        Spacer(minLength: 0)
                        Text(L.t("preview.synced")).font(.caption2).foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 10)
                }
                PDFPreview(url: url, page: page, zoom: zoom)
                    .frame(height: 225)
                    .clipped()
                HStack(spacing: 2) {
                    iconButton("chevron.left", "preview.previous", "page-prev") { page = max(0, page - 1); zoom = 0 }
                        .disabled(page == 0)
                    Text(L.f("preview.page", page + 1, pages)).font(.caption.monospacedDigit())
                        .accessibilityIdentifier("preview-page-number")
                    iconButton("chevron.right", "preview.next", "page-next") { page = min(pages - 1, page + 1); zoom = 0 }
                        .disabled(page + 1 == pages)
                    Spacer(minLength: 0)
                    iconButton("minus.magnifyingglass", "preview.zoomOut", "zoom-out") { zoom -= 1 }
                    iconButton("plus.magnifyingglass", "preview.zoomIn", "zoom-in") { zoom += 1 }
                }.padding(.horizontal, 4)
            }.surface(Color.white).clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private func modeButton(_ title: String, id: String, source: Bool) -> some View {
        Button { original = source } label: {
            Text(L.t(title)).font(.caption.weight(.semibold)).padding(.horizontal, 7)
                .frame(minWidth: 44, minHeight: 44)
                .background(original == source ? Theme.rose : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(original == source ? Theme.deepWine : Theme.muted)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(original == source ? .isSelected : [])
            .accessibilityIdentifier(id)
    }

    private func iconButton(_ icon: String, _ label: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L.t(label))
        .accessibilityIdentifier(id)
    }

    private func actions(_ result: PDFCompression) -> some View {
        VStack(spacing: 8) {
            if result.canExport {
                if model.index.ledger.savedIDs.contains(entry.id) {
                    Label(L.t("extension.saved"), systemImage: "checkmark")
                        .font(.caption).foregroundStyle(Theme.sageInk)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: L.t("extension.saved")))
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("saved-confirmation")
                }
                ActionButton(title: L.t("result.save"), icon: "square.and.arrow.down", id: "save-pdf") { save(entry) }
                if case .targetBytes(let limit) = result.mode {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { sharePDF; ruleButton(limit) }
                        VStack(spacing: 8) { sharePDF; ruleButton(limit) }
                    }
                } else {
                    sharePDF
                }
                Text(L.t("result.footer")).font(.caption).foregroundStyle(Theme.muted)
            } else if entry.original != nil {
                if result.quality == nil, result.outputBytes <= Limit.maximum {
                    ActionButton(title: L.f("result.adjust", Limit.label(result.outputBytes, exact: true)),
                                 icon: "arrow.up", id: "retry-higher") {
                        self.model.retry(self.entry, mode: .targetBytes(result.outputBytes), raster: result.content == .raster)
                    }
                }
                retryQuality
                if result.content == .text {
                    ActionButton(title: L.t("raster.try"), icon: "doc.viewfinder", id: "try-raster", secondary: true) {
                        model.screen = .rasterConsent(entry.id)
                    }
                }
            }
        }
    }

    private var retryQuality: some View {
        ActionButton(title: L.t("quality.retry"), icon: "slider.horizontal.3", id: "retry-quality", secondary: true) {
            self.model.screen = .qualityRetry(self.entry.id)
        }
    }

    private var sharePDF: some View {
        ActionButton(title: L.t("result.share"), icon: "square.and.arrow.up", id: "share-pdf", secondary: true) {
            if let url = model.checkExport(entry) { share([url]) }
        }
    }

    private func ruleButton(_ bytes: Int) -> some View {
        ActionButton(title: L.t("share.title"), icon: "slider.horizontal.3", id: "result-share-rule", secondary: true) {
            shareRule(bytes)
        }
    }

    private func back() {
        if model.fromBatch { model.screen = .batch } else { model.discardActive() }
    }
}

struct BatchScreen: View {
    @ObservedObject var model: AppModel
    let share: ([Any]) -> Void

    var body: some View {
        let passing = model.current.filter { $0.exportable != nil }
        let results = passing.compactMap(\.result)
        VStack(alignment: .leading, spacing: 16) {
            Text(L.t("batch.title")).font(.title2.bold()).accessibilityIdentifier("batch-title")
            Text(L.f(batchSummary, passing.count, model.current.count))
                .foregroundStyle(Theme.muted)
            VStack(spacing: 0) {
                ForEach(Array(model.current.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    EntryRow(entry: entry, alternate: index.isMultiple(of: 2) == false) {
                        model.fromBatch = true
                        model.screen = .result(entry.id)
                    }
                }
            }.padding(.horizontal, 11).surface(Color.white)
                .accessibilityElement(children: .contain).accessibilityIdentifier("batch-entries")
            if !results.isEmpty { totals(results) }
            ActionButton(title: L.t("batch.share"), icon: "square.and.arrow.up", id: "share-batch") {
                let urls = passing.compactMap { model.checkExport($0) }
                if !urls.isEmpty, passing.count == urls.count { share(urls.map { $0 as Any }) }
            }.disabled(passing.isEmpty)
            ActionButton(title: L.t("common.home"), icon: "house", id: "batch-home", secondary: true) { model.discardActive() }
        }
    }

    private func totals(_ results: [PDFCompression]) -> some View {
        let saved = results.reduce(0) { $0 + $1.savedBytes }
        let average = results.reduce(0.0) { sum, result in
            sum + Double(result.savedBytes) / Double(max(1, result.inputBytes))
        } / Double(results.count)
        return VStack(alignment: .leading, spacing: 14) {
            Label(L.t("batch.totals"), systemImage: "chart.bar.xaxis")
                .font(.headline).foregroundStyle(Theme.deepWine).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 12) {
                metric(Limit.label(saved), title: "batch.saved", fill: Theme.sage, ink: Theme.sageInk)
                metric(average.formatted(.percent.precision(.fractionLength(0))), title: "batch.average",
                       fill: Theme.blue, ink: Theme.blueInk)
            }
        }
        .padding(16)
        .surface(Theme.hero)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("batch-totals")
    }

    private func metric(_ value: String, title: String, fill: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
            Text(L.t(title)).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(fill, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private var batchSummary: String {
        let includesQuality = model.current.contains { entry in
            if case .quality = entry.mode { return true }
            return false
        }
        return includesQuality ? "quality.batchSummary" : "batch.summary"
    }
}
