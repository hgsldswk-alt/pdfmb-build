import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController, UIDocumentPickerDelegate {
    private let status = UILabel()
    private let stage = UIProgressView(progressViewStyle: .default)
    private let start = UIButton(type: .system)
    private let finish = UIButton(type: .system)
    private let save = UIButton(type: .system)
    private let raster = UIButton(type: .system)
    private let modes = UISegmentedControl(items: [L.t("mode.target"), L.t("mode.quality")])
    private let limits = UISegmentedControl(items: Limit.presets.map { Limit.label($0) })
    private let qualityMenu = UIButton(type: .system)
    private let strength = UISlider()
    private let qualityHelp = UILabel()
    private var quality: CompressionQuality = .balanced
    private var providers: [NSItemProvider] = []
    private var folder: URL?
    private var job: Task<[(URL, PDFCompression)], Never>?
    private var results: [(URL, PDFCompression)] = []
    private var resultFolder: URL?
    private var cachedSources: [URL] = []
    private var failures: [(String, Issue)] = []
    private var approvedMode: CompressionMode?
    private var mode: CompressionMode {
        modes.selectedSegmentIndex == 1 ? .quality(quality) : .targetBytes(Limit.presets[max(0, limits.selectedSegmentIndex)])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.98, green: 0.97, blue: 0.96, alpha: 1)
        view.tintColor = UIColor(red: 0.62, green: 0.17, blue: 0.23, alpha: 1)
        status.font = .preferredFont(forTextStyle: .body)
        status.adjustsFontForContentSizeCategory = true
        status.textAlignment = .center
        status.numberOfLines = 0
        status.text = L.t("extension.ready")
        status.accessibilityIdentifier = "extension-status"
        modes.selectedSegmentIndex = 0
        modes.accessibilityIdentifier = "extension-mode"
        modes.accessibilityLabel = L.t("mode.label")
        modes.addTarget(self, action: #selector(settingsChanged), for: .valueChanged)
        limits.selectedSegmentIndex = 0
        limits.accessibilityIdentifier = "extension-limit"
        limits.accessibilityLabel = L.t("mode.target")
        limits.addTarget(self, action: #selector(settingsChanged), for: .valueChanged)
        qualityMenu.accessibilityIdentifier = "extension-quality"
        qualityMenu.showsMenuAsPrimaryAction = true
        qualityMenu.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        qualityMenu.titleLabel?.adjustsFontForContentSizeCategory = true
        qualityMenu.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        qualityMenu.titleLabel?.numberOfLines = 0
        strength.minimumValue = 0
        strength.maximumValue = 100
        strength.accessibilityIdentifier = "extension-strength"
        strength.accessibilityLabel = L.t("quality.strength")
        strength.addTarget(self, action: #selector(strengthChanged), for: .valueChanged)
        qualityHelp.text = L.t("quality.hint")
        qualityHelp.font = .preferredFont(forTextStyle: .caption1)
        qualityHelp.adjustsFontForContentSizeCategory = true
        qualityHelp.numberOfLines = 0
        updateQuality()
        button(start, "extension.start", "extension-start", #selector(begin))
        button(save, "result.save", "extension-save", #selector(exportPDF))
        button(raster, "raster.try", "extension-raster", #selector(askRaster))
        button(finish, "common.close", "extension-close", #selector(close))
        stage.isHidden = true
        stage.accessibilityLabel = L.t("work.title")
        save.isHidden = true
        raster.isHidden = true

        let stack = UIStackView(arrangedSubviews: [status, modes, limits, qualityMenu, strength, qualityHelp,
                                                    stage, start, save, raster, finish])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
        ])

        providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }
        if providers.isEmpty || providers.count > PDFImport.batchLimit {
            status.text = (providers.isEmpty ? Issue.invalidPDF : Issue.tooMany).message
            start.isEnabled = false
        }
    }

    @objc private func settingsChanged() {
        if approvedMode != nil {
            approvedMode = nil
            status.text = L.t("extension.ready")
            start.setTitle(L.t("extension.start"), for: .normal)
            updateRasterButton()
        }
        updateQuality()
    }

    @objc private func strengthChanged() {
        quality = .custom(Int(strength.value.rounded()))
        settingsChanged()
    }

    private func updateQuality() {
        let enabled = modes.selectedSegmentIndex == 1
        limits.isHidden = enabled
        qualityMenu.isHidden = !enabled
        qualityHelp.isHidden = !enabled
        strength.isHidden = !enabled || !quality.isCustom
        strength.value = Float(quality.strength)
        strength.accessibilityValue = quality.formattedStrength
        qualityMenu.setTitle(quality.label, for: .normal)
        qualityMenu.accessibilityLabel = L.t("quality.strength")
        qualityMenu.accessibilityValue = quality.label
        qualityMenu.menu = UIMenu(children: (CompressionQuality.presets + [.custom(quality.strength)]).map { option in
            UIAction(title: option.isCustom ? L.t("home.custom") : option.label, state: option == self.quality ? .on : .off) {
                [weak self] _ in
                self?.quality = option
                self?.settingsChanged()
            }
        })
    }

    private func setSettingsEnabled(_ enabled: Bool) {
        modes.isEnabled = enabled
        limits.isEnabled = enabled
        qualityMenu.isEnabled = enabled
        strength.isEnabled = enabled
    }

    private func updateRasterButton() {
        raster.isHidden = !results.contains { !$0.1.canExport && $0.1.content == .text }
    }

    private func button(_ button: UIButton, _ key: String, _ id: String, _ action: Selector) {
        button.setTitle(L.t(key), for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.accessibilityIdentifier = id
        button.addTarget(self, action: action, for: .touchUpInside)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @objc private func askRaster() {
        guard let failed = results.first(where: { !$0.1.canExport && $0.1.content == .text })?.1 else { return }
        switch failed.mode {
        case .targetBytes(let bytes):
            modes.selectedSegmentIndex = 0
            limits.selectedSegmentIndex = Limit.presets.firstIndex(of: bytes) ?? 0
        case .quality(let setting):
            modes.selectedSegmentIndex = 1
            quality = setting
        }
        updateQuality()
        approvedMode = failed.mode
        status.text = L.t("raster.warning")
        start.setTitle(L.t("raster.approve"), for: .normal)
        raster.isHidden = true
    }

    @objc private func begin() {
        guard job == nil else { return }
        let mode = self.mode
        let rasterAllowed = approvedMode == mode
        approvedMode = nil
        start.isEnabled = false
        setSettingsEnabled(false)
        save.isHidden = true
        raster.isHidden = true
        stage.isHidden = false
        stage.progress = 0
        status.text = L.t("work.reading")
        finish.setTitle(L.t("common.cancel"), for: .normal)
        do {
            if folder == nil {
                let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                folder = path
            }
            guard let folder else { throw Issue.writeFailed }
            let run = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
            Task { [self] in
                defer {
                    self.job = nil
                    self.finish.isEnabled = true
                    self.stage.isHidden = true
                    self.finish.setTitle(L.t("common.close"), for: .normal)
                    self.start.setTitle(L.t("extension.start"), for: .normal)
                    self.setSettingsEnabled(true)
                    self.start.isEnabled = true
                    UIAccessibility.post(notification: .layoutChanged, argument: self.status)
                }
                if self.cachedSources.isEmpty {
                    var staged: [URL] = []
                    self.failures = []
                    for provider in self.providers {
                        if !self.finish.isEnabled { break }
                        do { staged.append(try await Self.stagePDF(provider, into: folder)) }
                        catch {
                            self.failures.append((provider.suggestedName ?? L.t("import.title"), Issue.from(error)))
                        }
                    }
                    if !self.finish.isEnabled {
                        for url in staged { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                        try? FileManager.default.removeItem(at: run)
                        self.status.text = Issue.cancelled.message
                        return
                    }
                    if staged.isEmpty {
                        self.status.text = self.failures.map { L.f("extension.item", $0.0, $0.1.message) }.joined(separator: "\n")
                        try? FileManager.default.removeItem(at: run)
                        return
                    }
                    self.cachedSources = staged
                }
                let inputs = self.cachedSources
                let progress = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let errors = AsyncStream<(String, Issue)>.makeStream()
                let task = Task.detached(priority: .userInitiated) {
                    defer { progress.continuation.finish(); errors.continuation.finish() }
                    var completed: [(URL, PDFCompression)] = []
                    for (index, input) in inputs.enumerated() {
                        if Task.isCancelled { break }
                        do {
                            let slot = run.appendingPathComponent(String(index), isDirectory: true)
                            try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
                            let url = slot.appendingPathComponent(PDFImport.outputName(input.lastPathComponent))
                            let result = try PDFCompressor.compress(input, to: url, mode: mode, allowRasterization: rasterAllowed) {
                                let fraction: Float
                                switch $0 {
                                case .checking(let page, let total), .verifying(let page, let total),
                                     .rendering(let page, let total, _):
                                    fraction = Float(page) / Float(max(1, total))
                                case .reading, .optimizing: fraction = 0
                                }
                                progress.continuation.yield((Float(index) + fraction) / Float(inputs.count))
                            }
                            completed.append((url, result))
                        } catch { errors.continuation.yield((input.lastPathComponent, Issue.from(error))) }
                    }
                    return completed
                }
                self.job = task
                for await update in progress.stream { self.stage.progress = update }
                let completed = await task.value
                var runIssues: [(String, Issue)] = []
                for await issue in errors.stream { runIssues.append(issue) }
                if task.isCancelled {
                    try? FileManager.default.removeItem(at: run)
                    self.status.text = Issue.cancelled.message
                    self.save.isHidden = self.results.allSatisfy { !$0.1.canExport }
                    self.updateRasterButton()
                    return
                }
                if let previous = self.resultFolder { try? FileManager.default.removeItem(at: previous) }
                self.resultFolder = run
                self.results = completed
                let passing = self.results.filter { $0.1.canExport }.count
                let summary: String
                switch mode {
                case .targetBytes: summary = "batch.summary"
                case .quality: summary = "quality.batchSummary"
                }
                var lines = [L.f(summary, passing, self.providers.count)]
                if case .quality = mode { lines.insert(mode.label, at: 0) }
                for (url, result) in self.results where !result.canExport {
                    let detail = result.quality == nil
                        ? L.f("extension.closest", Limit.label(result.outputBytes)) : L.t("quality.noCopyNote")
                    let slot = Int(url.deletingLastPathComponent().lastPathComponent)
                    let name = slot.flatMap { inputs.indices.contains($0) ? inputs[$0].lastPathComponent : nil }
                    lines.append(L.f("extension.item", name ?? url.lastPathComponent, detail))
                }
                lines += (self.failures + runIssues).map { L.f("extension.item", $0.0, $0.1.message) }
                self.status.text = lines.joined(separator: "\n")
                self.save.isHidden = passing == 0
                self.updateRasterButton()
            }
        } catch {
            status.text = Issue.from(error).message
            start.isEnabled = true
            setSettingsEnabled(true)
            stage.isHidden = true
        }
    }

    @objc private func exportPDF() {
        let passing = results.filter { $0.1.canExport }
        let urls = passing.compactMap { url, result in
            (try? PDFImport.size(url)) == result.outputBytes ? url : nil
        }
        guard !urls.isEmpty, urls.count == passing.count else { status.text = Issue.writeFailed.message; return }
        let panel = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        panel.delegate = self
        present(panel, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if !urls.isEmpty { status.text = L.t("extension.saved") }
    }

    @objc private func close() {
        if !start.isEnabled && !stage.isHidden {
            finish.isEnabled = false
            status.text = L.t("work.stopping")
            job?.cancel()
            return
        }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    private nonisolated static func stagePDF(_ provider: NSItemProvider, into folder: URL) async throws -> URL {
        let suggestedName = provider.suggestedName
        do {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { file, error in
                    continuation.resume(with: Result {
                        guard let file else { throw error ?? Issue.unreadable }
                        return try copy(file, into: folder, name: suggestedName)
                    })
                }
            }
        } catch {
            guard Issue.from(error) != .noSpace,
                  provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { throw error }
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                    continuation.resume(with: Result {
                        let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                        guard let url, url.isFileURL else { throw error ?? Issue.unreadable }
                        return try copy(url, into: folder, name: suggestedName)
                    })
                }
            }
        }
    }

    private nonisolated static func copy(_ url: URL, into folder: URL, name: String?) throws -> URL {
        let slot = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        let staged = slot.appendingPathComponent(PDFImport.outputName(name ?? url.lastPathComponent, compressed: false))
        do { try PDFImport.copy(url, to: staged) }
        catch {
            try? FileManager.default.removeItem(at: slot)
            throw error
        }
        return staged
    }
}
