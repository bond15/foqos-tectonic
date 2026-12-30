import Foundation
import SwiftUI
import PDFKit
import FoqosTectonicRuntime

@MainActor
final class ProjectStore: ObservableObject {
    @Published var project: URL?
    @Published var projects: [URL] = []
    @Published var files: [String] = []
    @Published var selected = ""
    @Published var root = ""
    @Published var source = "" {
        didSet {
            guard !loading, oldValue != source else { return }
            dirty = true
            save()
            if pdf != nil && !compiling && !dirty { status = "Saved • compile to refresh PDF" }
        }
    }
    @Published var pdf: PDFDocument?
    @Published var renderedRoot = ""
    @Published var compiling = false
    @Published var diagnostic: String?
    @Published var status = "Open a local LaTeX project"
    @Published var bundle: URL?
    private var loading = false
    private var dirty = false
    private var revision = 0

    private let fm = FileManager.default
    private var home: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var projectsDir: URL { home.appendingPathComponent("Projects", isDirectory: true) }
    private var bundlesDir: URL { home.appendingPathComponent("Bundles", isDirectory: true) }
    private var outputsDir: URL { home.appendingPathComponent("PDFs", isDirectory: true) }
    private let editable = Set(["duotex", "tex", "sty", "cls", "bib", "def", "cfg", "tikz", "ltx", "txt"])
    private var selectionKey: String { "root:" + (project?.lastPathComponent ?? "") }

    init() {
        do {
            try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: bundlesDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: outputsDir, withIntermediateDirectories: true)
            refreshProjects()
            #if DEBUG && targetEnvironment(simulator)
            if let testSource = ProcessInfo.processInfo.environment["DUOTEX_TEST_SOURCE"] {
                newProject()
                source = testSource
                return
            }
            #endif
            if let name = UserDefaults.standard.string(forKey: "selectedBundle") {
                let url = bundlesDir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { bundle = url }
            }
            if let name = UserDefaults.standard.string(forKey: "lastProject"),
               let url = projects.first(where: { $0.lastPathComponent == name }) {
                open(url)
            }
        } catch { diagnostic = error.localizedDescription }
    }

    private func refreshProjects() {
        projects = ((try? fm.contentsOfDirectory(at: projectsDir,
            includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func importProject(_ url: URL) {
        guard !compiling, save() else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var dest: URL?
        do {
            let directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            guard directory || url.pathExtension.lowercased() == "tex" else {
                throw LocalError("Extract the project ZIP in Files first, then import its folder or a .tex file.")
            }
            let name = directory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
            guard !name.isEmpty, !name.hasPrefix(".") else { throw LocalError("Choose a named file or folder.") }
            let target = uniqueLocation(in: projectsDir, name: name)
            guard !target.resolvingSymlinksInPath().path.hasPrefix(url.resolvingSymlinksInPath().path + "/") else {
                throw LocalError("Open the existing project from the folder menu.")
            }
            dest = target
            if directory {
                try copyTree(url, to: target)
            } else {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                try fm.copyItem(at: url, to: target.appendingPathComponent(url.lastPathComponent))
            }
            refreshProjects()
            open(target)
        } catch {
            if let dest { try? fm.removeItem(at: dest) }
            diagnostic = error.localizedDescription
        }
    }

    func newProject() {
        guard !compiling, save() else { return }
        do {
            let url = uniqueLocation(in: projectsDir, name: "Notes")
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try Self.sample.write(to: url.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            refreshProjects()
            open(url)
        } catch { diagnostic = error.localizedDescription }
    }

    private func uniqueLocation(in dir: URL, name: String) -> URL {
        var url = dir.appendingPathComponent(name)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(name) \(n)")
            n += 1
        }
        return url
    }

    func open(_ url: URL) {
        guard !compiling, save() else { return }
        loading = true
        project = url
        selected = ""
        source = ""
        loading = false
        dirty = false
        pdf = nil
        renderedRoot = ""
        diagnostic = nil
        UserDefaults.standard.set(url.lastPathComponent, forKey: "lastProject")
        files = relativeFiles(in: url).filter { editable.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        let tex = files.filter { $0.lowercased().hasSuffix(".tex") }
        let savedRoot = UserDefaults.standard.string(forKey: selectionKey)
        root = tex.first(where: { $0 == savedRoot })
            ?? tex.first(where: { $0 == "main.tex" })
            ?? tex.first(where: { path in
                (try? String(contentsOf: url.appendingPathComponent(path), encoding: .utf8).contains("\\documentclass")) == true
            }) ?? tex.first ?? ""
        status = projectBundle == nil ? "Local copy • edits autosaved" : "Project bundle ready • edits autosaved"
        if !root.isEmpty {
            select(root)
            let cached = outputsDir.appendingPathComponent(url.lastPathComponent)
                .appendingPathComponent(root).deletingPathExtension().appendingPathExtension("pdf")
            if let previous = PDFDocument(url: cached) { pdf = previous; renderedRoot = root }
        }
        else if let first = files.first { select(first) }
        else { status = "No editable LaTeX files found" }
    }

    func select(_ path: String) {
        guard path != selected, files.contains(path), let project, save() else { return }
        do {
            let contents = try String(contentsOf: project.appendingPathComponent(path), encoding: .utf8)
            loading = true
            selected = path
            source = contents
            loading = false
            dirty = false
        } catch { diagnostic = "Could not read \(path): \(error.localizedDescription)" }
    }

    var projectBundle: URL? {
        guard let path = project?.appendingPathComponent("duotex-bundle.zip"),
              let meta = try? path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              meta.isRegularFile == true, meta.isSymbolicLink != true else { return nil }
        return path
    }

    func setRoot(_ path: String) {
        guard let project, files.contains(path), path.lowercased().hasSuffix(".tex"), !compiling else { return }
        select(path)
        guard selected == path else { return }
        if path != root {
            let cached = outputsDir.appendingPathComponent(project.lastPathComponent)
                .appendingPathComponent(path).deletingPathExtension().appendingPathExtension("pdf")
            pdf = PDFDocument(url: cached)
            renderedRoot = pdf == nil ? "" : path
            diagnostic = nil
        }
        root = path
        UserDefaults.standard.set(path, forKey: selectionKey)
        status = "Compile target: \(path)"
    }

    @discardableResult
    func save() -> Bool {
        guard !loading, let project, !selected.isEmpty else { return true }
        if !dirty { return true }
        do {
            try source.write(to: project.appendingPathComponent(selected), atomically: true, encoding: .utf8)
            dirty = false
            revision += 1
            return true
        } catch {
            diagnostic = "Save failed: \(error.localizedDescription)"
            return false
        }
    }

    func importBundle(_ url: URL) {
        guard !compiling else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let isDir = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            guard isDir || ["zip", "ttb"].contains(url.pathExtension.lowercased()) else {
                throw LocalError("Select an extracted Tectonic bundle directory, .zip or .ttb file.")
            }
            let container = bundlesDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
            if isDir && container.resolvingSymlinksInPath().path.hasPrefix(url.resolvingSymlinksInPath().path + "/") {
                throw LocalError("Select the folder containing SHA256SUM.")
            }
            try fm.createDirectory(at: container, withIntermediateDirectories: true)
            let name = isDir ? "bundle" : "bundle." + url.pathExtension.lowercased()
            let target = container.appendingPathComponent(name)
            do {
                if isDir {
                    try copyTree(url, to: target)
                    guard fm.fileExists(atPath: target.appendingPathComponent("SHA256SUM").path) else {
                        throw LocalError("Missing SHA256SUM in bundle directory.")
                    }
                } else { try fm.copyItem(at: url, to: target) }
            } catch {
                try? fm.removeItem(at: container)
                throw error
            }
            bundle = target
            UserDefaults.standard.set(container.lastPathComponent + "/" + name, forKey: "selectedBundle")
            status = "Offline bundle imported"
        } catch { diagnostic = error.localizedDescription }
    }

    func useDefaultBundle() {
        guard !compiling else { return }
        bundle = nil
        UserDefaults.standard.removeObject(forKey: "selectedBundle")
        status = "Using built-in bundle"
    }

    func compile() {
        guard !compiling, let project, !root.isEmpty, save() else { return }
        let compileRoot = root
        let chosenBundle = projectBundle ?? bundle
        compiling = true
        diagnostic = nil
        status = "Compiling locally…"
        let snapshotRevision = revision
        let scratch = fm.temporaryDirectory.appendingPathComponent("duotex-" + UUID().uuidString)
        Task {
            defer {
                try? fm.removeItem(at: scratch)
                compiling = false
            }
            do {
                // Copy before entering the background compiler so the original project
                // is never overwritten by the bridge's fixed foqos-input.tex filename.
                try copyTree(project, to: scratch, compilingCopy: true)
                let input = scratch.appendingPathComponent(compileRoot)
                var text = try String(contentsOf: input, encoding: .utf8)
                // Optional project-local compatibility setup. The editor and on-disk
                // source remain identical to the desktop project.
                let prelude = input.deletingPathExtension().appendingPathExtension("duotex")
                if fm.fileExists(atPath: prelude.path) {
                    let setup = try String(contentsOf: prelude, encoding: .utf8)
                    text = setup + "\n" + text
                }
                // In a XeTeX spread the notes background can leave the next
                // frame's foreground white. Reapply the theme's actual foreground.
                // A project prelude providing its own hook takes precedence.
                if text.contains("show notes on second screen"),
                   !text.contains("env/beamer@framepauses/begin") {
                    text = #"\AddToHook{env/beamer@framepauses/begin}{\usebeamercolor[fg]{normal text}}"# + "\n" + text
                }
                let working = input.deletingLastPathComponent()
                for reserved in ["foqos-input.tex", "tectonic-output", "tectonic-format-cache", "fontconfig-cache", "fonts.conf"] {
                    // The input itself may legally be named foqos-input.tex.
                    if reserved == "foqos-input.tex", input.lastPathComponent == reserved { continue }
                    if fm.fileExists(atPath: working.appendingPathComponent(reserved).path) {
                        throw LocalError("Project contains a reserved compiler path: \(reserved). Rename it before compiling.")
                    }
                }
                let data = try await FoqosTectonicCompiler.compile(input: text,
                    workingDirectory: working, bundleURL: chosenBundle)
                guard let result = PDFDocument(data: data), result.pageCount > 0 else {
                    throw LocalError("The compiler did not return a readable PDF.")
                }
                pdf = result
                renderedRoot = compileRoot
                let out = outputsDir.appendingPathComponent(project.lastPathComponent, isDirectory: true)
                    .appendingPathComponent(compileRoot).deletingPathExtension().appendingPathExtension("pdf")
                do {
                    try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: out, options: .atomic)
                } catch {
                    diagnostic = "PDF rendered, but export failed: \(error.localizedDescription)"
                }
                status = revision == snapshotRevision
                    ? "Compiled offline • \(result.pageCount) pages"
                    : "PDF is from an earlier edit — compile again"
            } catch {
                diagnostic = error.localizedDescription
                status = pdf == nil ? "Compilation failed" : "Compilation failed • previous PDF retained"
            }
        }
    }

    private func relativeFiles(in directory: URL) -> [String] {
        guard let iterator = fm.enumerator(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return iterator.compactMap { item in
            guard let url = item as? URL,
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return String(url.path.dropFirst(directory.path.count + 1))
        }.sorted()
    }

    private func copyTree(_ from: URL, to: URL, compilingCopy: Bool = false) throws {
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: from.path) {
            if name.hasPrefix(".") { continue }
            let src = from.appendingPathComponent(name)
            if compilingCopy && (name == "duotex-bundle.zip" ||
                ["aux", "blg", "fdb_latexmk", "fls", "log", "nav", "snm", "toc", "out", "xdv"].contains(src.pathExtension)
                || name.hasSuffix(".synctex.gz")) { continue }
            let dst = to.appendingPathComponent(name)
            let meta = try src.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard meta.isSymbolicLink != true else { continue }
            if meta.isDirectory == true { try copyTree(src, to: dst, compilingCopy: compilingCopy) }
            else if meta.isRegularFile == true { try fm.copyItem(at: src, to: dst) }
        }
    }

    struct LocalError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static let sample = #"""
    \documentclass{article}
    \usepackage{amsmath,amssymb}
    \begin{document}
    \section*{Offline notes}
    \[ \forall A.\; A \to A \]
    \end{document}
    """#
}
