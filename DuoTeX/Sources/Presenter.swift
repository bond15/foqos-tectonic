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

private enum PresenterLayout: String, CaseIterable {
    case automatic = "Automatic"
    case sideBySide = "Side by Side"
    case stacked = "Stacked"

    func usesColumns(in size: CGSize) -> Bool {
        switch self {
        case .automatic: return size.width >= 560 || size.width > size.height
        case .sideBySide: return true
        case .stacked: return false
        }
    }

    var icon: String {
        switch self {
        case .automatic: return "rectangle.3.group"
        case .sideBySide: return "rectangle.split.2x1"
        case .stacked: return "rectangle.split.1x2"
        }
    }
}

struct Presenter: View {
    let deck: Presentation
    let onClose: (Int) -> Void
    @State private var index: Int
    @State private var split: CGFloat = 0.5
    @State private var timer = TalkClock()
    @AppStorage("presentation.layout") private var paneLayout: PresenterLayout = .automatic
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
                let horizontal = paneLayout.usesColumns(in: geometry.size)
                if let page = deck.document.page(at: index) {
                    spread(page, size: geometry.size, horizontal: horizontal)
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
        .onChange(of: paneLayout) { _ in
            // Changing layout should make both panes visible, even from full screen.
            if split == 0 || split == 1 { split = 0.5 }
        }
        .onChange(of: scenePhase) { phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .active || wasIdleDisabled
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = wasIdleDisabled }
    }

    private func spread(_ page: PDFPage, size: CGSize, horizontal: Bool) -> some View {
        let length = horizontal ? size.width : size.height
        let boundary = length * split
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        // The grip floats above the PDF. A collapsed pane takes no space, but
        // the whole 44-point drag target stays inside the presentation.
        let grip = min(44, length)
        let center = min(length - grip / 2, max(grip / 2, boundary))
        return layout {
            pane(page, notes: notesFirst, length: boundary, horizontal: horizontal)
            pane(page, notes: !notesFirst, length: length - boundary, horizontal: horizontal)
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            ZStack {
                if split > 0 && split < 1 {
                    Color.gray.frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
                }
                Capsule()
                    .fill(.white)
                    .frame(width: horizontal ? 4 : 36, height: horizontal ? 36 : 4)
                    .padding(5)
                    .background(.black.opacity(0.65), in: Capsule())
            }
            .frame(width: horizontal ? grip : size.width, height: horizontal ? size.height : grip)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("presenterSpread"))
                .onChanged { drag in
                    guard length > 0 else { return }
                    let position = horizontal ? drag.location.x : drag.location.y
                    let fraction = position / length
                    if fraction <= 0.10 { split = 0 }
                    else if fraction >= 0.90 { split = 1 }
                    else { split = fraction }
                })
            .onTapGesture(count: 2) { split = 0.5 }
            .accessibilityElement()
            .accessibilityIdentifier("presentationDivider")
            .accessibilityLabel(horizontal ? "Left pane width" : "Top pane height")
            .accessibilityValue("\(Int((split * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                let ticks = (split * 10).rounded() + (direction == .increment ? 1 : -1)
                split = min(1, max(0, ticks / 10))
            }
            .accessibilityAction(named: "Equal panes") { split = 0.5 }
            .position(x: horizontal ? center : size.width / 2, y: horizontal ? size.height / 2 : center)
        }
        .coordinateSpace(name: "presenterSpread")
    }

    private func pane(_ page: PDFPage, notes: Bool, length: CGFloat, horizontal: Bool) -> some View {
        PagePane(page: page, notes: notes, step: step)
            .accessibilityLabel(notes ? "Speaker notes" : "Slide")
            .accessibilityIdentifier(notes ? "speakerNotes" : "currentSlide")
            .accessibilityAction { step(1) }
            .accessibilityAction(named: "Go back") { step(-1) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(width: horizontal ? length : nil, height: horizontal ? nil : length)
            .background(Color(white: notes ? 0.09 : 0.04))
            .clipped()
            .allowsHitTesting(length > 0)
            .accessibilityHidden(length == 0)
    }

    private func step(_ direction: Int) {
        let next = index + direction
        guard next >= 0, next < count else { return }
        if direction > 0 && !timer.hasStarted { timer.toggle(at: now) }
        index = next
    }

    private var layoutMenu: some View {
        Menu {
            Picker("Split layout", selection: $paneLayout) {
                ForEach(PresenterLayout.allCases, id: \.self) { choice in
                    Label(choice.rawValue, systemImage: choice.icon).tag(choice)
                }
            }
            .pickerStyle(.inline)
        } label: {
            symbol(paneLayout == .stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
        }
        .accessibilityLabel("Split layout")
        .accessibilityValue(paneLayout.rawValue)
        .accessibilityIdentifier("presentationLayout")
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { onClose(index) } label: { symbol("xmark") }
                .accessibilityLabel("Exit presentation")
                .keyboardShortcut(.escape, modifiers: [])
            Button { notesFirst.toggle() } label: {
                symbol(paneLayout == .stacked ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
            }
            .accessibilityLabel("Swap panes")
            layoutMenu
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
    let step: (Int) -> Void

    func makeUIView(context: Context) -> HalfPageView {
        HalfPageView(frame: .zero)
    }

    func updateUIView(_ view: HalfPageView, context: Context) {
        view.step = step
        view.show(page, notes: notes)
    }
}

/// Draw one half of the current spread without changing the original PDF's crop boxes.
/// Each pane zooms and pans independently. Only the current page is retained.
private final class HalfPageView: UIScrollView, UIScrollViewDelegate {
    var step: ((Int) -> Void)?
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
        addGestureRecognizer(reset)
        let advance = UITapGestureRecognizer(target: self, action: #selector(tapSlide))
        advance.require(toFail: reset)
        addGestureRecognizer(advance)

        // Reserve one-finger horizontal drags for navigation only at fit scale.
        // Pinching and zoomed scrolling stay with UIScrollView.
        let turn = UIPanGestureRecognizer(target: self, action: #selector(turnPage(_:)))
        turn.maximumNumberOfTouches = 1
        addGestureRecognizer(turn)
        panGestureRecognizer.require(toFail: turn)
        pageTurn = turn
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func show(_ page: PDFPage, notes: Bool) {
        guard surface.page !== page || surface.notes != notes else { return }
        surface.page = page
        surface.notes = notes
        maximumZoomScale = 5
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
        accessibilityValue = "100%"
        guard let pdf = page.pageRef, let half = SpreadHalf(pdf) else { return }
        let fit = half.fit(in: size)
        surface.contentScaleFactor = traitCollection.displayScale
        surface.frame = CGRect(x: 0, y: 0, width: half.width * fit, height: half.height * fit)
        surface.setNeedsDisplay()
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
        accessibilityValue = "\(Int((scale * 100).rounded()))%"
        surface.contentScaleFactor = traitCollection.displayScale * min(scale, 2)
        surface.setNeedsDisplay()
    }

    private weak var pageTurn: UIPanGestureRecognizer?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let turn = pageTurn, gestureRecognizer === turn {
            let velocity = turn.velocity(in: self)
            return zoomScale <= 1.01 && !isZooming && abs(velocity.x) > abs(velocity.y)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func turnPage(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended, zoomScale <= 1.01, !isZooming else { return }
        let delta = gesture.translation(in: self)
        guard abs(delta.x) >= 30, abs(delta.x) > abs(delta.y) else { return }
        step?(delta.x < 0 ? 1 : -1)
    }

    @objc private func tapSlide() {
        if !surface.notes && zoomScale <= 1.01 { step?(1) }
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
        let point = gesture.location(in: surface)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }
}

/// Geometry in PDF points, before fitting a single half into a presenter pane.
private struct SpreadHalf {
    let crop: CGRect
    let width: CGFloat
    let height: CGFloat
    let rotation: CGFloat

    init?(_ pdf: CGPDFPage) {
        let box = pdf.getBoxRect(.cropBox).intersection(pdf.getBoxRect(.mediaBox))
        guard !box.isEmpty else { return nil }
        crop = box
        let sideways = pdf.rotationAngle % 180 != 0
        width = (sideways ? box.height : box.width) / 2
        height = sideways ? box.width : box.height
        rotation = -CGFloat(pdf.rotationAngle) * .pi / 180
    }

    func fit(in pane: CGSize) -> CGFloat {
        min(pane.width / width, pane.height / height)
    }
}

private final class PageSurface: UIView {
    var page: PDFPage?
    var notes = false
    override func draw(_ rect: CGRect) {
        guard let pdf = page?.pageRef, let half = SpreadHalf(pdf),
              !bounds.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        // Explicitly enlarge as well as shrink. The center of the spread
        // belongs at the left edge of notes and the right edge of slides.
        let fit = half.fit(in: bounds.size)
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.scaleBy(x: fit, y: -fit)
        context.translateBy(x: notes ? -half.width / 2 : half.width / 2, y: 0)
        context.rotate(by: half.rotation)
        context.translateBy(x: -half.crop.midX, y: -half.crop.midY)
        context.drawPDFPage(pdf)
    }
}
