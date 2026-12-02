import SwiftUI

struct HomeScreen: View {
    @ObservedObject var model: AppModel
    let choose: () -> Void
    let link: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text(L.t("home.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                ToolButton(title: L.t("settings.title"), icon: "slider.horizontal.3", id: "open-rules") {
                    model.screen = .settings
                }
            }
            hero
            VStack(spacing: 12) {
                CompressionModeButtons(byQuality: $model.byQuality)
                if model.byQuality {
                    QualityControls(selection: $model.selectedQuality)
                } else {
                    targets
                }
            }
            recent
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-screen")
    }

    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t(model.byQuality ? "home.qualityHero" : "home.hero")).font(.title2.bold())
            Text(L.t("home.subtitle")).font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private var art: some View {
        Image("BookPress").resizable().scaledToFit().frame(maxWidth: 158)
            .accessibilityHidden(true)
    }

    private var hero: some View {
        VStack(spacing: 12) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    heroCopy
                    art.frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 10) {
                    heroCopy.frame(maxWidth: .infinity, alignment: .leading)
                    art
                }
                .frame(minHeight: 114)
            }
            Heading(title: L.t("import.title"))
            ActionButton(title: L.t("import.files"), icon: "folder", id: "choose-pdf", action: choose)
            ActionButton(title: L.t("import.link"), icon: "link", id: "open-pdf-link", secondary: true, action: link)
            Text(L.t("import.locations")).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Text(L.t("home.privacy")).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .padding(16)
        .surface(Theme.hero, border: Theme.color(0xE9D6C7))
    }

    private var targets: some View {
        VStack(spacing: 10) {
            Heading(title: L.t("home.target"), note: L.f("home.perFile", Limit.label(model.selectedLimit, exact: true)))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 9) {
                tile(Limit.label(Limit.standard), "home.web", "scope", Theme.rose, Theme.deepWine, id: "limit-2",
                     selected: model.selectedLimit == Limit.standard) { model.apply(Limit.standard) }
                tile(Limit.label(5_000_000), "home.attachment", "doc.text", Theme.blue, Theme.blueInk, id: "limit-5",
                     selected: model.selectedLimit == 5_000_000) { model.apply(5_000_000) }
                tile(Limit.label(10_000_000), "home.email", "envelope", Theme.sage, Theme.sageInk, id: "limit-10",
                     selected: model.selectedLimit == 10_000_000) { model.apply(10_000_000) }
                tile(L.t("home.custom"), "home.customNote", "plus.forwardslash.minus", Theme.apricot, Theme.apricotInk,
                     id: "limit-custom", selected: !Limit.presets.contains(model.selectedLimit)) { model.screen = .custom }
            }
        }
    }

    private func tile(_ title: String, _ caption: String, _ icon: String, _ fill: Color, _ ink: Color,
                      id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconBadge(icon: icon, fill: fill, ink: ink, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(id == "limit-custom" ? .subheadline : .title3, design: .rounded, weight: .bold))
                        .foregroundStyle(selected ? Theme.deepWine : Theme.ink)
                    Text(L.t(caption)).font(.caption2).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.trailing, selected ? 8 : 0)
            .frame(minHeight: 70)
            .surface(selected ? Theme.color(0xFCF2F1) : .white, border: selected ? Theme.wine : Theme.sand)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.wine).font(.caption)
                        .padding(6).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private var recent: some View {
        let entries = model.archiveEntries
        return VStack(alignment: .leading, spacing: 10) {
            Heading(title: L.t("recent.title"))
            if entries.isEmpty {
                VStack(spacing: 10) {
                    ZStack {
                        IconBadge(icon: "doc", fill: Theme.blue, ink: Theme.blueInk, size: 48)
                        IconBadge(icon: "arrow.down.right.and.arrow.up.left", fill: Theme.rose, ink: Theme.deepWine, size: 26)
                            .offset(x: -28, y: 7)
                        IconBadge(icon: "checkmark", fill: Theme.sage, ink: Theme.sageInk, size: 24)
                            .offset(x: 25, y: 14)
                    }
                    .accessibilityHidden(true)
                    Text(L.t("recent.empty")).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(16)
                .surface(Color.white)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider() }
                        EntryRow(entry: entry, alternate: index.isMultiple(of: 2) == false) {
                            model.fromBatch = false
                            model.screen = .result(entry.id)
                        }
                    }
                }
                .padding(.horizontal, 11)
                .surface(Color.white)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("recent-results")
            }
        }
    }
}

struct CompressionModeButtons: View {
    @Binding var byQuality: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            modeButton("mode.target", icon: "scope", id: "mode-target", quality: false)
            modeButton("mode.quality", icon: "slider.horizontal.3", id: "mode-quality", quality: true)
        }
    }

    private func modeButton(_ key: String, icon: String, id: String, quality: Bool) -> some View {
        let selected = byQuality == quality
        return Button { byQuality = quality } label: {
            Label(L.t(key), systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? Theme.deepWine : Theme.muted)
                .background(selected ? Theme.rose : .white, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.wine : Theme.sand) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

struct QualityControls: View {
    @Binding var selection: CompressionQuality
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Heading(title: L.t("quality.strength"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                choice(.detail, title: .detail, icon: "photo", fill: Theme.blue, ink: Theme.blueInk, id: "quality-detail")
                choice(.balanced, title: .balanced, icon: "slider.horizontal.3", fill: Theme.sage, ink: Theme.sageInk, id: "quality-balanced")
                choice(.compact, title: .compact, icon: "arrow.down.right.and.arrow.up.left", fill: Theme.rose, ink: Theme.deepWine, id: "quality-compact")
                choice(.custom(selection.strength), title: nil, icon: "dial.min", fill: Theme.apricot, ink: Theme.apricotInk, id: "quality-custom")
            }
            if selection.isCustom {
                Text(selection.formattedStrength)
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .accessibilityIdentifier("quality-percent")
                Slider(value: Binding(get: { Double(self.selection.strength) },
                                      set: { self.selection = .custom(Int($0)) }), in: 0...100, step: 1) {
                    Text(L.t("quality.strength"))
                } minimumValueLabel: {
                    Text((0.0).formatted(.percent))
                } maximumValueLabel: {
                    Text((1.0).formatted(.percent))
                }
                .accessibilityValue(selection.formattedStrength)
                .accessibilityIdentifier("quality-slider")
            }
            Text(L.t("quality.hint")).font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .surface(Color.white)
    }

    private func choice(_ quality: CompressionQuality, title: CompressionQuality?, icon: String,
                        fill: Color, ink: Color, id: String) -> some View {
        let selected = selection == quality
        return Button { selection = quality } label: {
            HStack(spacing: 7) {
                IconBadge(icon: icon, fill: fill, ink: ink)
                Text(title?.label ?? L.t("home.custom")).font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? Theme.deepWine : Theme.ink)
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(minHeight: 52)
            .background(selected ? Theme.rose : Theme.screen, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

struct QualityRetryScreen: View {
    @ObservedObject var model: AppModel
    let entry: Entry
    @State var selection: CompressionQuality

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L.t("quality.retry")).font(.title2.bold()).accessibilityIdentifier("quality-retry-title")
            Text(entry.name).font(.subheadline).foregroundStyle(Theme.muted)
            QualityControls(selection: $selection)
            ActionButton(title: L.t("extension.start"), icon: "arrow.clockwise", id: "apply-quality-retry") {
                self.model.retry(self.entry, mode: .quality(self.selection))
            }
            ActionButton(title: L.t("common.back"), icon: "chevron.backward", id: "quality-retry-back", secondary: true) {
                self.model.screen = .result(self.entry.id)
            }
        }
    }
}

struct WorkScreen: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L.t("work.title")).font(.title2.bold())
            Text(model.workingName).font(.headline).lineLimit(2).accessibilityIdentifier("working-document")
            Text(model.jobMode.label)
                .font(.subheadline).foregroundStyle(Theme.muted)
            if model.total > 1 {
                Text(L.f("work.batch", model.position, model.total)).font(.caption).foregroundStyle(Theme.muted)
            }
            if let fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            Text(model.stopping ? L.t("work.stopping") : stage).font(.subheadline)
                .accessibilityIdentifier("work-stage")
            ActionButton(title: L.t("common.cancel"), icon: "xmark", id: "cancel-work", secondary: true) {
                model.cancel()
            }.disabled(model.stopping)
        }
        .padding(16)
        .surface(Color.white)
    }

    private var fraction: Double? {
        switch model.progress {
        case .checking(let page, let total), .verifying(let page, let total), .rendering(let page, let total, _):
            Double(max(0, page - 1)) / Double(max(1, total))
        case .reading, .optimizing: nil
        }
    }

    private var stage: String {
        switch model.progress {
        case .reading: L.t("work.reading")
        case .checking(let page, let total): L.f("work.checking", page, total)
        case .optimizing:
            if case .quality = model.jobMode { L.t("quality.optimizing") } else { L.t("work.optimizing") }
        case .verifying(let page, let total): L.f("work.verifying", page, total)
        case .rendering(let page, let total, let pass): L.f("work.rendering", pass, page, total)
        }
    }
}
