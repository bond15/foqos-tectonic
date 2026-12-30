import SwiftUI
import PDFKit
import UIKit

/// Pages from Beamer's "show notes on second screen=right" layout.
struct Presentation: Identifiable {
    let id = UUID()
    let document: PDFDocument
    let start: Int
}

struct TalkClock {
    private var accumulated: TimeInterval = 0
    private var start: TimeInterval?
    private(set) var hasStarted = false
    var running: Bool { start != nil }

    func elapsed(at now: TimeInterval) -> Int {
        Int(accumulated + max(0, now - (start ?? now)))
    }

    mutating func toggle(at now: TimeInterval) {
        if let start {
            accumulated += max(0, now - start)
            self.start = nil
        } else {
            hasStarted = true
            start = now
        }
    }

    static func formatted(_ seconds: Int) -> String {
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

struct Presenter: View {
    let deck: Presentation
    let onClose: (Int) -> Void
    @State private var index: Int
    @State private var timer = TalkClock()
    @AppStorage("presentation.notesFirst") private var notesFirst = true
    @State private var wasIdleDisabled = false
    @Environment(\.scenePhase) private var scenePhase

    init(deck: Presentation, onClose: @escaping (Int) -> Void) {
        self.deck = deck
        self.onClose = onClose
        _index = State(initialValue: min(max(0, deck.start), max(0, deck.document.pageCount - 1)))
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var count: Int { deck.document.pageCount }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let horizontal = geometry.size.width >= 560 || geometry.size.width > geometry.size.height
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: 1)) : AnyLayout(VStackLayout(spacing: 1))
                if let page = deck.document.page(at: index) {
                    layout {
                        pane(page, notes: notesFirst)
                        pane(page, notes: !notesFirst)
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
            Divider()
            controls
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear {
            wasIdleDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .active || wasIdleDisabled
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = wasIdleDisabled }
    }

    @ViewBuilder private func pane(_ page: PDFPage, notes: Bool) -> some View {
        if notes {
            PagePane(page: page, notes: true)
                .accessibilityLabel("Speaker notes")
                .accessibilityIdentifier("speakerNotes")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.09))
                .clipped()
        } else {
            PagePane(page: page, notes: false)
                .accessibilityLabel("Slide")
                .accessibilityIdentifier("currentSlide")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.04))
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 30).onEnded { swipe in
                    if abs(swipe.translation.width) > abs(swipe.translation.height) {
                        step(swipe.translation.width < 0 ? 1 : -1)
                    }
                })
                .onTapGesture { step(1) }
                .accessibilityAction { step(1) }
        }
    }

    private func step(_ direction: Int) {
        let next = index + direction
        guard next >= 0, next < count else { return }
        if direction > 0 && !timer.hasStarted { timer.toggle(at: now) }
        index = next
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { onClose(index) } label: { symbol("xmark") }
                .accessibilityLabel("Exit presentation")
                .keyboardShortcut(.escape, modifiers: [])
            Button { notesFirst.toggle() } label: { symbol("arrow.left.arrow.right") }
                .accessibilityLabel("Swap panes")
            Spacer(minLength: 0)
            Button { timer.toggle(at: now) } label: {
                HStack(spacing: 5) {
                    Image(systemName: timer.running ? "pause.fill" : "play.fill").font(.caption)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(TalkClock.formatted(timer.elapsed(at: now)))
                            .font(.system(.headline, design: .monospaced)).monospacedDigit()
                            .accessibilityIdentifier("elapsedTime")
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(timer.running ? Color.mint : Color.white)
            .accessibilityLabel(timer.running ? "Pause timer" : "Start timer")
            .accessibilityValue(TalkClock.formatted(timer.elapsed(at: now)))
            .keyboardShortcut(.space, modifiers: [])
            Button { timer = TalkClock() } label: { symbol("arrow.counterclockwise") }
                .accessibilityLabel("Reset timer")
            Spacer(minLength: 0)
            Button { step(-1) } label: { symbol("chevron.left") }
                .disabled(index == 0)
                .accessibilityLabel("Previous slide")
                .keyboardShortcut(.leftArrow, modifiers: [])
            Text("\(index + 1)/\(count)")
                .font(.subheadline.monospacedDigit()).accessibilityIdentifier("slidePosition")
            Button { step(1) } label: { symbol("chevron.right") }
                .disabled(index + 1 >= count)
                .accessibilityLabel("Next slide")
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(.horizontal, 4).padding(.vertical, 4)
        .buttonStyle(.borderless).tint(.white)
        .background(Color(white: 0.11))
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).frame(minWidth: 38, minHeight: 44).contentShape(Rectangle())
    }
}

private struct PagePane: UIViewRepresentable {
    let page: PDFPage
    let notes: Bool

    func makeUIView(context: Context) -> HalfPageView {
        HalfPageView(frame: .zero)
    }

    func updateUIView(_ view: HalfPageView, context: Context) {
        view.show(page, notes: notes)
    }
}

/// Draw one half of the current spread without changing the original PDF's crop boxes.
/// The notes can be zoomed and panned independently. Only the current page is retained.
private final class HalfPageView: UIScrollView, UIScrollViewDelegate {
    private let surface = PageSurface()
    private var lastSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        isAccessibilityElement = true
        surface.backgroundColor = .white
        surface.contentMode = .redraw
        addSubview(surface)
        let reset = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        reset.numberOfTapsRequired = 2
        surface.addGestureRecognizer(reset)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func show(_ page: PDFPage, notes: Bool) {
        guard surface.page !== page || surface.notes != notes else { return }
        surface.page = page
        surface.notes = notes
        isUserInteractionEnabled = notes
        maximumZoomScale = notes ? 5 : 1
        lastSize = .zero
        setNeedsLayout()
        surface.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size != lastSize, size.width > 0, size.height > 0, let page = surface.page else { return }
        lastSize = size
        setZoomScale(1, animated: false)
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return }
        let ratio = (box.width * 0.5) / box.height
        let w = min(size.width, size.height * ratio)
        surface.frame = CGRect(x: 0, y: 0, width: w, height: w / ratio)
        contentSize = surface.frame.size
        contentOffset = .zero
        centerPage()
    }

    private func centerPage() {
        surface.center = CGPoint(x: max(bounds.width, contentSize.width) / 2,
                                 y: max(bounds.height, contentSize.height) / 2)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { surface }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPage() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        surface.contentScaleFactor = traitCollection.displayScale * min(scale, 2)
        surface.setNeedsDisplay()
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
        let point = gesture.location(in: surface)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }
}

private final class PageSurface: UIView {
    var page: PDFPage?
    var notes = false
    override func draw(_ rect: CGRect) {
        guard let pdf = page?.pageRef, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        context.translateBy(x: notes ? -bounds.width : 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let full = CGRect(x: 0, y: 0, width: 2 * bounds.width, height: bounds.height)
        context.concatenate(pdf.getDrawingTransform(.cropBox, rect: full, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(pdf)
    }
}
