import Cocoa
import ApplicationServices
import Carbon.HIToolbox

struct FocusTarget {
    let application: NSRunningApplication
    let applicationElement: AXUIElement
    let window: AXUIElement
    let element: AXUIElement

    // Only read the identity, role/subrole and settable capability of an AX
    // control. Never request AXValue, selected text, title or window content.
    private static func elementAttribute(_ source: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(source, name as CFString, &value) == .success,
              let value = value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func stringAttribute(_ source: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(source, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func capture() -> FocusTarget? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated else { return nil }
        let applicationElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = elementAttribute(applicationElement, kAXFocusedWindowAttribute),
              let element = elementAttribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
              let role = stringAttribute(element, kAXRoleAttribute),
              role == kAXTextFieldRole || role == kAXTextAreaRole else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == app.processIdentifier else { return nil }
        let subrole = stringAttribute(element, kAXSubroleAttribute)
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success,
              settable.boolValue, subrole != kAXSecureTextFieldSubrole else { return nil }
        return FocusTarget(application: app, applicationElement: applicationElement, window: window, element: element)
    }

    func matchesCurrent() -> Bool {
        guard !application.isTerminated, let current = FocusTarget.capture() else { return false }
        return CloudCore.allowFocusedTarget(
            expectedPID: application.processIdentifier, currentPID: current.application.processIdentifier,
            sameProcessIdentity: current.application.launchDate == application.launchDate &&
                current.application.bundleIdentifier == application.bundleIdentifier,
            sameWindow: CFEqual(window, current.window), sameElement: CFEqual(element, current.element),
            editable: true, secure: IsSecureEventInputEnabled()
        )
    }
}

