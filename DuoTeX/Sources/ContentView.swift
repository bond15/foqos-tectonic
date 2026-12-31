import SwiftUI
import UniformTypeIdentifiers
import PDFKit

@MainActor
struct ContentView: View {
    @StateObject private var store = ProjectStore()
    @State private var importing = false
    @State private var searching = false
    @State private var importKind: ImportKind = .project
    @State private var compactPreview = false
    @State private var showLog = false
    @State private var focused = false
    @State private var presentation: Presentation?
    @State private var preview = PreviewPosition()
    @AppStorage("workspace.layout") private var workspaceLayout: PaneLayout = .automatic
    @SceneStorage("workspace.split") private var split: Double = 0.50
    @SceneStorage("workspace.hideSource") private var hideSource = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool

    enum ImportKind { case project, source, bundle }

    var body: some View {
        VStack(spacing: 0) {
            if !focused {
                header
                Divider()
            }
            GeometryReader { geometry in
                workspace(in: geometry.size)
            }
            if !focused {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: store.compiling ? "hourglass" : "internaldrive")
                    Text(store.status).font(.caption).lineLimit(2).accessibilityIdentifier("buildStatus")
                    Spacer()
                    if store.diagnostic != nil {
                        Button("Build log") { showLog = true }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .statusBarHidden(focused)
        .fullScreenCover(item: $presentation) { session in
            Presenter(deck: session) { last in
                presentation = nil
                preview.seek(last)
            }
        }
        .onChange(of: workspaceLayout) { _ in
            hideSource = false
            if editing { compactPreview = false }
        }
        .onChange(of: store.project) { _ in
            focused = false
            hideSource = false
            compactPreview = false
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: importKind == .project ? [.folder] : [.data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    if importKind != .bundle { store.importProject(url) }
                    else { store.importBundle(url) }
                }
            case .failure(let error): store.diagnostic = error.localizedDescription
            }
        }
        .sheet(isPresented: $showLog) {
            NavigationView {
                ScrollView {
                    Text(store.diagnostic ?? "No errors")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle("Compiler diagnostics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showLog = false }
                } }
            }
        }
    }

    private func workspace(in size: CGSize) -> some View {
        // Automatic keeps the original source/PDF tabs on a small screen.
        let tabs = workspaceLayout == .automatic && size.width < 600
        let stacked = workspaceLayout == .stacked
        let showingEditor = tabs ? !compactPreview : !hideSource
        let showingPDF = !tabs || compactPreview
        let divided = showingEditor && showingPDF
        let length = stacked ? size.height : size.width
        let grip = min(18, length)
        let source = tabs ? length : max(0, length * CGFloat(split) - grip / 2)
        let pdf = divided ? max(0, length - source - grip) : length
        let panes = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))

        return VStack(spacing: 0) {
            if tabs && !focused {
                Picker("Workspace", selection: $compactPreview) {
                    Text("Source").tag(false)
                    Text("PDF").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(8)
            }
            panes {
                // Keep the editor and PDF mounted when the axis or visibility changes.
                sourcePane
                    .frame(width: stacked ? nil : source, height: stacked ? source : nil)
                    .frame(width: stacked ? nil : (showingEditor ? source : 0),
                           height: stacked ? (showingEditor ? source : 0) : nil, alignment: .topLeading)
                    .clipped()
                    .accessibilityHidden(!showingEditor)
                    .allowsHitTesting(showingEditor)
                workspaceDivider(stacked: stacked, length: length, thickness: divided ? grip : 0)
                previewPane(compactLayout: tabs)
                    .frame(width: stacked ? nil : pdf, height: stacked ? pdf : nil)
                    .frame(width: stacked ? nil : (showingPDF ? pdf : 0), alignment: .trailing)
                    .clipped()
                    .allowsHitTesting(showingPDF)
                    .accessibilityHidden(!showingPDF)
            }
            .coordinateSpace(name: "workspace")
        }
        .overlay(alignment: .bottomTrailing) {
            if focused { focusBar(showTabs: tabs) }
        }
        .onChange(of: showingEditor) { visible in
            if !visible { searching = false; editing = false }
        }
    }

    private func workspaceDivider(stacked: Bool, length: CGFloat, thickness: CGFloat) -> some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground)
            Capsule().fill(.secondary).frame(width: stacked ? 34 : 4, height: stacked ? 4 : 34)
        }
        .frame(width: stacked ? nil : thickness, height: stacked ? thickness : nil)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(coordinateSpace: .named("workspace")).onChanged { drag in
            guard thickness > 0, length > 0 else { return }
            let point = stacked ? drag.location.y : drag.location.x
            split = min(0.72, max(0.28, Double(point / length)))
        })
        .onTapGesture(count: 2) { split = 0.5 }
        .allowsHitTesting(thickness > 0)
        .accessibilityElement()
        .accessibilityIdentifier("workspaceDivider")
        .accessibilityLabel(stacked ? "Source height" : "Source width")
        .accessibilityValue("\(Int((split * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            split = min(0.72, max(0.28, split + (direction == .increment ? 0.05 : -0.05)))
        }
        .accessibilityHidden(thickness == 0)
    }

    private var workspaceMenu: some View {
        PaneLayoutMenu(selection: $workspaceLayout, identifier: "workspaceLayout")
    }

    private func compile() {
        searching = false
        editing = false
        store.compile()
        compactPreview = true
    }

    private func toggleFocus() {
        searching = false
        focused.toggle()
    }

    private var focusButton: some View {
        Button(action: toggleFocus) {
            Image(systemName: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(minWidth: 36, minHeight: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(focused ? "Exit focus" : "Focus mode")
        .accessibilityIdentifier("toggleFocus")
        .keyboardShortcut("f", modifiers: [.command, .shift])
    }

    private var hasSpread: Bool {
        guard let page = store.pdf?.page(at: 0) else { return false }
        let box = page.bounds(for: .cropBox)
        return box.height > 0 && box.width / box.height > 2.1
    }

    @ViewBuilder private var presentButton: some View {
        if hasSpread, let document = store.pdf {
            Button {
                editing = false
                searching = false
                presentation = Presentation(document: document, start: preview.index)
            } label: {
                Label("Present", systemImage: "play.rectangle")
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 38, minHeight: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("presentDeck")
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(store.compiling)
        }
    }

    private func focusBar(showTabs: Bool) -> some View {
        HStack(spacing: 2) {
            if store.diagnostic != nil {
                Button { showLog = true } label: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .frame(width: 38, height: 42)
                }.accessibilityLabel("Build log")
            }
            workspaceMenu
            if showTabs {
                Button {
                    editing = false
                    compactPreview.toggle()
                } label: {
                    Image(systemName: compactPreview ? "chevron.left.forwardslash.chevron.right" : "doc.richtext")
                        .frame(width: 38, height: 42)
                }.accessibilityLabel(compactPreview ? "Source" : "PDF")
            }
            if hasSpread {
                presentButton.labelStyle(.iconOnly).frame(width: 38, height: 42)
            }
            Button(action: compile) {
                Group {
                    if store.compiling { ProgressView() } else { Image(systemName: "play.fill") }
                }.frame(width: 38, height: 42)
            }
            .accessibilityLabel("Compile")
            .keyboardShortcut("b", modifiers: .command)
            .disabled(store.compiling || store.root.isEmpty)
            focusButton
        }
        .padding(.horizontal, 5)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
        .padding(10)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Menu {
                Button { importKind = .project; importing = true } label: {
                    Label("Import project folder", systemImage: "folder")
                }
                Button { importKind = .source; importing = true } label: {
                    Label("Import one .tex file", systemImage: "doc")
                }
                Button { store.newProject() } label: {
                    Label("New article", systemImage: "plus")
                }
                if !store.projects.isEmpty {
                    Divider()
                    ForEach(store.projects, id: \.path) { project in
                        Button(project.lastPathComponent) { store.open(project) }
                    }
                }
                Divider()
                if store.projectBundle != nil {
                    Label("Using project bundle", systemImage: "archivebox.fill")
                } else {
                    Button { importKind = .bundle; importing = true } label: {
                        Label("Import offline TeX bundle", systemImage: "archivebox")
                    }
                    if store.bundle != nil {
                        Button("Use built-in bundle") { store.useDefaultBundle() }
                    }
                }
            } label: {
                Label(store.project?.lastPathComponent ?? "DuoTeX", systemImage: "folder")
                    .font(.headline).lineLimit(1)
            }
            .disabled(store.compiling)
            .accessibilityIdentifier("projectMenu")
            Spacer(minLength: 2)
            workspaceMenu
            focusButton
            if !store.selected.isEmpty {
                Button {
                    hideSource = false
                    compactPreview = false
                    editing = true
                    searching = true
                } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Find in source")
            }
            if editing { Button("Done") { searching = false; editing = false } }
            Button(action: compile) {
                if store.compiling { ProgressView().tint(.white) }
                else { Label("Compile", systemImage: "play.fill").font(.subheadline.weight(.semibold)) }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("b", modifiers: .command)
            .disabled(store.compiling || store.root.isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var sourcePane: some View {
        VStack(spacing: 0) {
            if !focused {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(store.files, id: \.self) { path in
                            Button { store.select(path) } label: {
                                if path == store.selected { Label(path, systemImage: "checkmark") }
                                else { Text(path) }
                            }
                        }
                    } label: {
                        Label(store.selected.isEmpty ? "Source" : store.selected, systemImage: "doc.text")
                            .font(.caption.weight(.semibold)).lineLimit(1)
                    }
                    .disabled(store.files.isEmpty)
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(store.files.filter { $0.lowercased().hasSuffix(".tex") }, id: \.self) { path in
                            Button { store.setRoot(path) } label: {
                                if path == store.root { Label(path, systemImage: "checkmark") }
                                else { Text(path) }
                            }
                        }
                    } label: {
                        Label(store.root.isEmpty ? "Root" : store.root, systemImage: "scope").font(.caption).lineLimit(1).truncationMode(.middle)
                    }
                    .disabled(store.compiling || store.files.isEmpty)
                }
                .frame(minHeight: 36)
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .background(Color(uiColor: .secondarySystemBackground))
                Divider()
            }
            if store.selected.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text").font(.largeTitle).foregroundStyle(.secondary)
                    Button("Import LaTeX project") { importKind = .project; importing = true }
                    Button("New article") { store.newProject() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TextEditor(text: $store.source)
                    .findNavigator(isPresented: $searching)
                    .id(store.selected)
                    .font(.system(size: 13, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("sourceEditor")
                    .focused($editing)
                    .padding(4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func previewPane(compactLayout: Bool) -> some View {
        VStack(spacing: 0) {
            if !focused {
                HStack {
                    Button {
                        searching = false
                        editing = false
                        if compactLayout {
                            compactPreview = false
                        } else {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                hideSource.toggle()
                            }
                        }
                    } label: {
                        Label(compactLayout || hideSource ? "Show editor" : "Hide editor",
                              systemImage: compactLayout || hideSource ? "sidebar.left" : "rectangle.expand.horizontal")
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                    .accessibilityIdentifier("toggleEditor")
                    Spacer()
                    presentButton
                    if let pdf = store.pdf { Text("\(store.renderedRoot) · \(pdf.pageCount) pages").lineLimit(1).font(.caption).foregroundStyle(.secondary) }
                }
                .frame(minHeight: 36)
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .background(Color(uiColor: .secondarySystemBackground))
                Divider()
            }
            if let pdf = store.pdf {
                PDFPreview(document: pdf, position: preview)
                    .accessibilityIdentifier("pdfPreview")
                    .id(store.renderedRoot)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.on.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Compile to preview").font(.subheadline)
                    Text("Typesetting runs on this device.").font(.caption).foregroundStyle(.secondary)
                    if store.diagnostic != nil {
                        Button("View compiler log") { showLog = true }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
    }
}

@MainActor
private final class PreviewPosition {
    weak var view: PDFView?
    var index: Int {
        guard let view, let doc = view.document, let page = view.currentPage else { return 0 }
        let index = doc.index(for: page)
        return index < doc.pageCount ? index : 0
    }
    func seek(_ index: Int) {
        guard let view, let page = view.document?.page(at: index) else { return }
        view.go(to: page)
    }
}

private struct PDFPreview: UIViewRepresentable {
    let document: PDFDocument
    let position: PreviewPosition
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        position.view = view
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        guard view.document !== document else { return }
        let index: Int
        if let page = view.currentPage, let previous = view.document { index = previous.index(for: page) }
        else { index = 0 }
        view.document = document
        if let page = document.page(at: min(max(0,index), document.pageCount - 1)) { view.go(to: page) }
    }
}
