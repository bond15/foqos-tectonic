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
    @SceneStorage("workspace.split") private var split: Double = 0.50
    @SceneStorage("workspace.hideSource") private var hideSource = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool

    enum ImportKind { case project, source, bundle }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { geometry in
                let width = geometry.size.width
                let wide = width >= 600
                let showingEditor = wide ? !hideSource : !compactPreview
                let showingPDF = wide || compactPreview
                let editorWidth = wide ? max(0, width * CGFloat(split) - 9) : width
                let pdfWidth = wide && showingEditor ? max(0, width - editorWidth - 18) : width

                VStack(spacing: 0) {
                    if !wide {
                        Picker("Workspace", selection: $compactPreview) {
                            Text("Source").tag(false)
                            Text("PDF").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(8)
                    }
                    HStack(spacing: 0) {
                        // Keep both views mounted. Cropping the outer frame leaves
                        // the editor selection and scroll offset in the same view.
                        sourcePane
                            .frame(width: editorWidth)
                            .frame(width: showingEditor ? editorWidth : 0, alignment: .leading)
                            .clipped()
                            .accessibilityHidden(!showingEditor)
                            .allowsHitTesting(showingEditor)
                        ZStack {
                            Color(uiColor: .secondarySystemBackground)
                            Capsule().fill(.secondary).frame(width: 4, height: 34)
                        }
                        .frame(width: wide && showingEditor ? 18 : 0)
                        .clipped()
                        .contentShape(Rectangle())
                        .gesture(DragGesture(coordinateSpace: .named("workspace")).onChanged {
                            guard width >= 600, !hideSource else { return }
                            split = min(0.72, max(0.28, Double($0.location.x / width)))
                        })
                        .accessibilityElement()
                        .accessibilityLabel("Source width")
                        .accessibilityValue("\(Int(split * 100)) percent")
                        .accessibilityAdjustableAction { direction in
                            split = min(0.72, max(0.28, split + (direction == .increment ? 0.05 : -0.05)))
                        }
                        .accessibilityHidden(!wide || !showingEditor)
                        previewPane(compactLayout: !wide)
                            .frame(width: pdfWidth)
                            .frame(width: showingPDF ? pdfWidth : 0, alignment: .trailing)
                            .clipped()
                            .allowsHitTesting(showingPDF)
                            .accessibilityHidden(!showingPDF)
                    }
                    .coordinateSpace(name: "workspace")
                }
                .onChange(of: showingEditor) { visible in
                    if !visible { searching = false; editing = false }
                }
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: store.compiling ? "hourglass" : "internaldrive")
                Text(store.status).font(.caption).lineLimit(2)
                Spacer()
                if store.diagnostic != nil {
                    Button("Build log") { showLog = true }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(Color(uiColor: .systemBackground))
        .onChange(of: store.project) { _ in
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
            Spacer(minLength: 2)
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
            Button {
                searching = false
                editing = false
                store.compile()
                compactPreview = true
            } label: {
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
                    .focused($editing)
                    .padding(4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func previewPane(compactLayout: Bool) -> some View {
        VStack(spacing: 0) {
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
                if let pdf = store.pdf { Text("\(store.renderedRoot) · \(pdf.pageCount) pages").lineLimit(1).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 36)
            .padding(.vertical, 4)
            .padding(.horizontal, 10)
            .background(Color(uiColor: .secondarySystemBackground))
            Divider()
            if let pdf = store.pdf {
                PDFPreview(document: pdf)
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

private struct PDFPreview: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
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
