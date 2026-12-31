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
    private var selection: Selection?
    private var panel: ChoicePanel?
    private var panelWatch: Timer?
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
        case 49, 125, 126:
            guard !raw.isEmpty else { return false }
            let opening = selection == nil
            if opening {
                selection = Selection(raw, preview: shown)
                guard let state = selection, event.keyCode != 49 || NSMaxRange(state.range) == shown.utf16.count else {
                    commitComposition(sender)
                    return false
                }
            }
            if event.keyCode == 49 || !opening {
                let backwards = event.keyCode == 126 || (event.keyCode == 49 && event.modifierFlags.contains(.shift))
                selection?.cycle(backwards ? -1 : 1)
            }
            return present(client)
        case 123, 124:
            guard selection != nil else {
                commitComposition(sender)
                return false
            }
            selection?.move(event.keyCode == 123 ? -1 : 1)
            return present(client)
        case 51, 53:
            if selection != nil {
                dismiss()
                break
            }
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
            if selection != nil || raw.count >= 128 { commitComposition(sender); owner = sender as AnyObject }
            raw += text
        }
        shown = raw.isEmpty ? "" : convert(raw)
        client.setMarkedText(NSAttributedString(string: shown), selectionRange: NSRange(location: shown.utf16.count, length: 0), replacementRange: current)
        return true
    }

    private func present(_ client: IMKTextInput) -> Bool {
        guard let state = selection, allowed(client) else { reset(); return false }
        shown = state.text
        let marked = NSMutableAttributedString(string: shown)
        marked.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: state.range)
        client.setMarkedText(marked, selectionRange: state.range, replacementRange: current)
        // Marking text can synchronously end the session or change the active client.
        guard selection != nil, owner === client as AnyObject, allowed(client) else { reset(); return true }
        var rect = NSRect.zero
        _ = client.attributes(forCharacterIndex: state.range.location, lineHeightRectangle: &rect)
        guard selection != nil, owner === client as AnyObject, allowed(client) else { reset(); return true }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { reset(); return true }
        if panel == nil { panel = ChoicePanel() }
        panel?.show(state, at: rect)
        panelWatch?.invalidate()
        panelWatch = nil
        // A focus change can enable secure input without sending another key to the IME.
        if panel?.isVisible == true {
            panelWatch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                if IsSecureEventInputEnabled() || self.owner == nil {
                    self.reset()
                } else if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid || self.panel?.isOnActiveSpace != true {
                    self.hidePanel()
                } else if AXIsProcessTrusted() && Self.focusedFieldIsSecure(pid) != false {
                    self.reset()
                }
            }
        }
        return true
    }

    private func dismiss() {
        selection = nil
        hidePanel()
    }

    private func hidePanel() {
        panelWatch?.invalidate()
        panelWatch = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func reset() {
        dismiss()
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
    guard var single = Selection("kanji", preview: convert("kanji")),
          single.choice == "感じ", var yesterday = Selection("kinou", preview: convert("kinou")), yesterday.text == "昨日", Selection("hello", preview: convert("hello")) == nil,
          var mixed = Selection("kyouhaharnexusnokanji", preview: convert("kyouhaharnexusnokanji")) else { exit(2) }
    yesterday.cycle(1)
    guard yesterday.text == "機能" else { exit(7) }
    single.cycle(1)
    guard single.text == "漢字" else { exit(3) }
    single.cycle(-1)
    guard single.text == "感じ" else { exit(4) }
    mixed.cycle(1)
    mixed.cycle(1)
    let corrected = mixed.text
    mixed.move(-1)
    mixed.move(-1)
    guard mixed.choice == "今日は", corrected == "今日はharnexusの漢字" else { exit(5) }
    mixed.move(1)
    mixed.move(1)
    guard mixed.choice == "漢字", mixed.text == corrected else { exit(6) }
    print("感じ → 漢字 /", corrected)
    for input in ["kyouha", "kyouhaharnexus", "kyouhaharnexustosabiql", "harnexusnokaihatu", "sabiqlwotsukatteiru", "CodexdePRworebyuusuru", "KtordeAPIwojissousuru", "AlloyDBnisetsuzokusuru", "Neovimwohiraku", "OpenTelemetrywotamesu", "useEffectwokesu", "task-dispatchwoyomu"] {
        print(convert(input))
    }
    exit(0)
}
guard let id = Bundle.main.bundleIdentifier,
      let server = IMKServer(name: id + "_Connection", bundleIdentifier: id) else { exit(1) }
withExtendedLifetime(server) { NSApplication.shared.run() }
