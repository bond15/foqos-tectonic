# DuoTeX

An offline LaTeX editor for iOS 16 and later using this checkout's Swift package, PDFKit and local storage.

## Install and edit

1. Open the DuoTeX iOS run in Actions. Extract the unsigned device IPA from the artifact, then sign and install it using your normal development or sideloading setup. If signing expires during a trip the app may stop opening, so check the validity period before leaving.
2. Extract your project in Files and keep a local copy. Use **Import project folder** on the directory containing the main documents. Only open projects you trust. The app copies the selected folder into its Documents/Projects directory. Changes autosave to that copy.
3. Use the crosshair menu to change the main document and jump to its source. The left file menu opens a dependency for editing while retaining the same compile target. Tap Compile to rebuild. The wide layout has a draggable divider. In a compact window choose Source or PDF.
4. Output files live under On My iPhone → DuoTeX → PDFs. Copy your edited project out of Projects before uninstalling the app.

## Packages

The small upstream bundle supports the new article example. A complex project needs a matching offline Tectonic bundle. Place it **inside the project folder** as `duotex-bundle.zip` before importing. Leave that inner ZIP compressed. The local project bundle takes priority. For other projects an optional ZIP or TTB can be selected from the folder menu. No package requests are made by the app.

An optional UTF-8 file named `NAME.duotex` is prepended to `NAME.tex` only in the temporary compile copy. This lets a project supply macros for XeTeX without changing its portable source. Diagnostic line numbers include those extra lines. The bridge's job name is `foqos-input`. Shell escape is off. If a build fails, the last successful preview stays available under the same root.

## Build

From this checkout run `cd DuoTeX && xcodegen generate` on Apple Silicon with Xcode and XcodeGen. Open DuoTeX.xcodeproj and set your signing team to install locally. The CI workflow uses the local package and produces a device IPA without signing. It needs no credentials or project documents. The upstream MIT notice and third-party notices apply to the dependencies.

## Before relying on a project offline

With Wi-Fi and cellular disabled, launch from a cold start, import the local folder, and compile each root. Change a visible word in each, compile again, check the resulting previews, and reopen the app. Check bibliography, overlays and fonts against your desktop PDFs. XeTeX layout can differ from pdfLaTeX.

### Reading a full-width PDF

Use **Hide editor** in the PDF pane to collapse the source, and **Show editor** to restore your split. The editor stays mounted while hidden. With a hardware keyboard, use Option-Command-S for the panel and Command-B to compile. In a narrow window use the Source and PDF tabs.
