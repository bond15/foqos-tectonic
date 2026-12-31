import SwiftUI

enum PaneLayout: String, CaseIterable {
    case automatic = "Automatic"
    case sideBySide = "Side by Side"
    case stacked = "Stacked"

    func presenterUsesColumns(in size: CGSize) -> Bool {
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

struct PaneLayoutMenu: View {
    @Binding var selection: PaneLayout
    let identifier: String

    var body: some View {
        Menu {
            Picker("Split layout", selection: $selection) {
                ForEach(PaneLayout.allCases, id: \.self) { choice in
                    Label(choice.rawValue, systemImage: choice.icon).tag(choice)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: selection == .stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                .frame(minWidth: 38, minHeight: 42)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Split layout")
        .accessibilityValue(selection.rawValue)
        .accessibilityIdentifier(identifier)
    }
}
