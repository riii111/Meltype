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
    private weak var owner: AnyObject?
    private var raw = ""
    private var shown = ""
    private let current = NSRange(location: NSNotFound, length: 0)

    private func allowed(_ client: IMKTextInput) -> Bool {
        guard !IsSecureEventInputEnabled(), let app = client.bundleIdentifier(),
              !app.isEmpty, app != "com.apple.loginwindow", app != "com.apple.SecurityAgent",
              let front = NSWorkspace.shared.frontmostApplication,
              app == front.bundleIdentifier else { return false }
        // Never request Accessibility privileges. Use the upstream check when already trusted.
        return !AXIsProcessTrusted() || Self.focusedFieldIsSecure(front.processIdentifier) == false
    }

    private static func focusedFieldIsSecure(_ pid: pid_t) -> Bool? {
        let application = AXUIElementCreateApplication(pid)
        // 応答しないアプリからの取得で打鍵を長く止めない。
        AXUIElementSetMessagingTimeout(application, 0.02)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let field = value as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.02)
        var subrole: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
        if result == .success, let name = subrole as? String {
            return name == kAXSecureTextFieldSubrole
        }
        guard result == .noValue || result == .attributeUnsupported else { return nil }
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String else { return nil }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) ? false : nil
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let client = sender as? IMKTextInput, allowed(client) else {
            reset()
            return false
        }
        if owner !== sender as AnyObject { reset() }
        owner = sender as AnyObject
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
                  let ch = text.first, ch.isASCII, ch.isLetter || (ch == "-" && !raw.isEmpty) else {
                commitComposition(sender)
                return false
            }
            if raw.count >= 128 { commitComposition(sender); owner = sender as AnyObject }
            raw += text
        }
        shown = raw.isEmpty ? "" : convert(raw)
        client.setMarkedText(NSAttributedString(string: shown), selectionRange: NSRange(location: shown.utf16.count, length: 0), replacementRange: current)
        return true
    }

    private func reset() {
        owner = nil
        raw = ""
        shown = ""
    }

    override func commitComposition(_ sender: Any!) {
        let text = owner === sender as AnyObject ? shown : ""
        reset()
        guard !text.isEmpty, let client = sender as? IMKTextInput, allowed(client) else { return }
        client.insertText(NSAttributedString(string: text), replacementRange: current)
    }

    override func activateServer(_ sender: Any!) {
        reset()
        super.activateServer(sender)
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
