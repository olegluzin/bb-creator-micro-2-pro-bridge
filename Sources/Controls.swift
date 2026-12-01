import AppKit

final class HardwareControls {
    private let output = folder.appendingPathComponent("control-events.json")
    private let feedback = folder.appendingPathComponent("control-feedback.json")
    private var presses: [[String: Any]] = []
    private var pressTime: Double?
    private var held = false
    private var cancelKeyDown = false
    private let commands = [12:"dial-left", 13:"dial-right", 15:"up", 16:"left", 17:"down", 18:"right"]

    var ready: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "dev.bb.desktop" }

    var cancelLit: Bool {
        guard ready, let data = try? Data(contentsOf: feedback),
              let state = try? objectOf(data), let expires = state["expires"] as? Double else { return false }
        return expires > Date().timeIntervalSince1970 * 1000
    }

    func reset() {
        pressTime = nil
        held = false
        cancelKeyDown = false
    }

    func receive(_ notifications: inout [(String, Object)], cancelKey: Int?, onHold: () -> Void) {
        var actions: [String] = []
        let now = ProcessInfo.processInfo.systemUptime
        let active = ready
        if !active { reset() }

        notifications.removeAll { _, event in
            guard let code = agentCode(event), let act = event["act"] as? Int else { return false }
            if code == cancelKey && (cancelKeyDown || (act == 1 && cancelLit)) {
                if act == 1 && !cancelKeyDown { actions.append("cancel") }
                cancelKeyDown = act == 1
                return true
            }
            guard (12...18).contains(code) else { return false }
            guard active else { return true }
            if code == 14 {
                if act == 1, pressTime == nil { pressTime = now }
                if act == 0 {
                    if pressTime != nil && !held { actions.append("dial-click") }
                    pressTime = nil
                    held = false
                }
            } else if act == 1, let command = commands[code] {
                actions.append(command)
            }
            return true
        }

        if let pressTime, now - pressTime >= 0.65, !held {
            held = true
            onHold()
        }
        guard !actions.isEmpty else { return }
        let timestamp = Date().timeIntervalSince1970 * 1000
        presses.removeAll { timestamp - ($0["at"] as? Double ?? 0) > 1_500 }
        for action in actions {
            presses.append(["id":UUID().uuidString, "action":action, "at":timestamp])
        }
        presses = Array(presses.suffix(48))
        if let data = try? dataOf(presses) {
            try? data.write(to: output, options:.atomic)
        }
    }
}
