import SwiftUI
import AppKit

struct ToolsMenuButton: NSViewRepresentable {
    enum Entry {
        case command(String, Bool, () -> Void)
        case separator

        static func item(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> Entry {
            .command(title, enabled, action)
        }
    }

    @Environment(\.isEnabled) private var isEnabled
    let entries: [Entry]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.openMenu(_:)))
        button.isBordered = false
        button.isTransparent = true
        button.setAccessibilityLabel("Tools")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.entries = entries
        button.isEnabled = isEnabled
    }

    final class Coordinator: NSObject {
        var entries: [Entry] = []

        @objc func openMenu(_ button: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (index, entry) in entries.enumerated() {
                switch entry {
                case .separator:
                    menu.addItem(.separator())
                case let .command(title, enabled, _):
                    let item = NSMenuItem(title: title, action: #selector(performItem(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = index
                    item.isEnabled = enabled
                    menu.addItem(item)
                }
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: button)
        }

        @objc func performItem(_ sender: NSMenuItem) {
            guard entries.indices.contains(sender.tag),
                  case let .command(_, true, action) = entries[sender.tag] else { return }
            action()
        }
    }
}
