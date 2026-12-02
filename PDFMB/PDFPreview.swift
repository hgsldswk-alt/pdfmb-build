import PDFKit
import SwiftUI

struct PDFPreview: UIViewRepresentable {
    let url: URL
    let page: Int
    let zoom: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.usePageViewController(false)
        view.displayBox = .cropBox
        view.backgroundColor = UIColor(Theme.sand)
        view.autoScales = true
        view.accessibilityIdentifier = "pdf-preview"
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        let state = context.coordinator
        guard state.url != url || state.page != page || state.zoom != zoom else { return }

        let preserve = state.page == page && state.url != nil
        let scroll = state.scrollView(in: view)
        let fit = view.scaleFactorForSizeToFit
        let previousScale = preserve && fit > 0 ? view.scaleFactor / fit : 1
        let relative = preserve ? scroll.map(state.relativeOffset) : nil
        if state.url != url { view.document = PDFDocument(url: url) }
        if let target = view.document?.page(at: page) { view.go(to: target) }
        state.url = url
        state.page = page
        state.zoom = zoom
        state.generation += 1
        let generation = state.generation

        DispatchQueue.main.async {
            guard state.generation == generation else { return }
            view.layoutIfNeeded()
            let fit = view.scaleFactorForSizeToFit
            guard fit.isFinite, fit > 0 else { return }
            let magnification = max(1, min(6, max(previousScale, 1) * (zoom == state.lastAppliedZoom ? 1
                : pow(1.35, CGFloat(zoom - state.lastAppliedZoom)))))
            view.autoScales = false
            view.minScaleFactor = fit
            view.maxScaleFactor = fit * 6
            view.scaleFactor = fit * magnification
            state.lastAppliedZoom = zoom
            view.layoutIfNeeded()
            if let relative, let scroll = state.scrollView(in: view) { state.restore(relative, in: scroll) }
        }
    }

    final class Coordinator {
        var url: URL?
        var page = -1
        var zoom = 0
        var lastAppliedZoom = 0
        var generation = 0

        func scrollView(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(in: child) { return scroll }
            }
            return nil
        }

        func relativeOffset(_ scroll: UIScrollView) -> CGPoint {
            let inset = scroll.adjustedContentInset
            let maxX = scroll.contentSize.width + inset.left + inset.right - scroll.bounds.width
            let maxY = scroll.contentSize.height + inset.top + inset.bottom - scroll.bounds.height
            return CGPoint(x: maxX > 0 ? (scroll.contentOffset.x + inset.left) / maxX : 0.5,
                           y: maxY > 0 ? (scroll.contentOffset.y + inset.top) / maxY : 0.5)
        }

        func restore(_ value: CGPoint, in scroll: UIScrollView) {
            let inset = scroll.adjustedContentInset
            let width = max(0, scroll.contentSize.width + inset.left + inset.right - scroll.bounds.width)
            let height = max(0, scroll.contentSize.height + inset.top + inset.bottom - scroll.bounds.height)
            scroll.setContentOffset(CGPoint(x: min(1, max(0, value.x)) * width - inset.left,
                                            y: min(1, max(0, value.y)) * height - inset.top), animated: false)
        }
    }
}
