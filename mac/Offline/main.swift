// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors
import Carbon
import InputMethodKit

func convert(_ raw: String) -> String {
    guard let output = offline_read(raw) else { return raw }
    defer { offline_free(output) }
    return String(cString: output)
}

@objc(MeltypeInputController)
final class MeltypeInputController: IMKInputController {
    private var raw = ""
    private var shown = ""
    private let current = NSRange(location: NSNotFound, length: 0)

    private func allowed(_ client: IMKTextInput) -> Bool {
        guard !IsSecureEventInputEnabled(), let app = client.bundleIdentifier(),
              !app.isEmpty, app != "com.apple.loginwindow", app != "com.apple.SecurityAgent",
              app == NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return true
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let client = sender as? IMKTextInput, allowed(client) else {
            reset()
            return false
        }
        guard event.type == .keyDown else { return false }
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            commitComposition(sender)
            return false
        }
        switch event.keyCode {
        case 51, 53:
            guard !raw.isEmpty else { return false }
            if event.keyCode == 53 { reset() } else { raw.removeLast() }
        case 36, 76:
            guard !raw.isEmpty else { return false }
            commitComposition(sender)
            return true
        default:
            guard let text = event.characters, text.utf8.count == 1,
                  let ch = text.first, ch.isASCII, ch.isLetter || ch.isNumber || ch == "-" else {
                commitComposition(sender)
                return false
            }
            if raw.count >= 128 { commitComposition(sender) }
            raw += text
        }
        shown = raw.isEmpty ? "" : convert(raw)
        client.setMarkedText(NSAttributedString(string: shown), selectionRange: NSRange(location: shown.utf16.count, length: 0), replacementRange: current)
        return true
    }

    private func reset() {
        raw = ""
        shown = ""
    }

    override func commitComposition(_ sender: Any!) {
        let text = shown
        reset()
        guard !text.isEmpty, let client = sender as? IMKTextInput, allowed(client) else { return }
        client.insertText(NSAttributedString(string: text), replacementRange: current)
    }

    override func deactivateServer(_ sender: Any!) {
        reset()
        super.deactivateServer(sender)
    }
}

guard let path = Bundle.main.resourcePath, offline_open(path) == 1 else { exit(1) }
if CommandLine.arguments.contains("--check") {
    for input in ["kyouha", "kyouhaharnexus", "kyouhaharnexustosabiql", "harnexusnokaihatu", "sabiqlwotsukatteiru", "CodexdePRworebyuusuru", "KtordeAPIwojissousuru", "AlloyDBnisetsuzokusuru", "Neovimwohiraku", "OpenTelemetrywotamesu", "useEffectwokesu", "task-dispatchwoyomu"] {
        print(convert(input))
    }
    exit(0)
}
guard let id = Bundle.main.bundleIdentifier,
      let server = IMKServer(name: id + "_Connection", bundleIdentifier: id) else { exit(1) }
withExtendedLifetime(server) { NSApplication.shared.run() }
