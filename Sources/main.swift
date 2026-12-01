import AppKit
import CryptoKit

let fm = FileManager.default
let appName = "BB Creator Micro 2 Pro Bridge"
let folder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(appName)
let backups = folder.appendingPathComponent("backups")
let settingsURL = folder.appendingPathComponent("settings.json")
let legacySettingsURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("bridge-key-order.json")

func loadPreferences() throws -> BridgePreferences {
    let url = fm.fileExists(atPath: settingsURL.path) ? settingsURL : legacySettingsURL
    return try BridgePreferences.load(from: url)
}

func savePreferences(_ settings: BridgePreferences) throws {
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try settings.save(to: settingsURL)
}

func digest(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
func same(_ a: Data, _ b: Data) throws -> Bool { try dataOf(objectOf(a)) == dataOf(objectOf(b)) }
func backup(_ data: Data) throws {
    try fm.createDirectory(at:backups, withIntermediateDirectories:true)
    let url = backups.appendingPathComponent("keymap-\(digest(data)).json")
    if !fm.fileExists(atPath:url.path) { try data.write(to:url, options:.withoutOverwriting) }
    guard try Data(contentsOf:url) == data else { throw Failure("Ошибка проверки копии карты с устройства") }
}

func report(_ line: String) {
    // Keep the latest observation, with no thread titles or keyboard input.
    try? fm.createDirectory(at:folder,withIntermediateDirectories:true)
    let date = ISO8601DateFormatter().string(from:Date())
    try? Data("\(date) \(line)\n".utf8).write(to:folder.appendingPathComponent("last-event.txt"),options:.atomic)
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:650,height:325), styleMask:[.titled,.closable,.miniaturizable], backing:.buffered,defer:false)
    let status = NSTextField(wrappingLabelWithString:"Проверка соединения…")
    let action = NSButton(title:"Настроить слой BB", target:nil, action:#selector(configure))
    let colorTest = NSButton(title:"Проверить цвет первой кнопки",target:nil,action:#selector(testFirstKey))
    let preferencesButton = NSButton(title: "Настройки…", target: nil, action: #selector(showSettings))
    var testStarted: Date?
    let list = NSTextField(wrappingLabelWithString:"")
    var device: Pad?, configured = false
    var padLayout: PadLayout = .chats
    private var hasExtraControls = false
    private let hardwareControls = HardwareControls()
    private let settingsLink = SettingsLink()
    private var layoutWriteError: Error?
    var nextConnect = Date.distantPast, nextList = Date.distantPast, pins: [ThreadRow] = []
    var lastLayer: Layer?, lastRGB: Data?, lastIDs: [String] = [], tickBusy = false
    var keyOrder: [Int] = []
    var calibrating = false, calibrationKeys: [Int] = []
    var settingsWindow: BridgeSettingsWindow?, statusItem: NSStatusItem?
    var completionLights = CompletionLights()
    var down = Set<Int>()
    var message = ""
    func applicationDidFinishLaunching(_ note: Notification) {
        if !fm.fileExists(atPath: settingsURL.path), fm.fileExists(atPath: legacySettingsURL.path) {
            try? savePreferences(loadPreferences())
        }
        setUpMenus()
        window.title = appName
        window.isReleasedWhenClosed = false
        let controls = NSStackView(views: [action, colorTest, preferencesButton])
        let stack = NSStackView(views:[status, list, controls])
        stack.orientation = .vertical; stack.spacing = 18; stack.alignment = .leading
        stack.frame = NSRect(x:22,y:20,width:606,height:285)
        status.preferredMaxLayoutWidth = 600; list.preferredMaxLayoutWidth = 600
        stack.distribution = .gravityAreas; window.contentView?.addSubview(stack); action.target = self; colorTest.target = self; colorTest.isEnabled = false
        preferencesButton.target = self
        action.isEnabled = false
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
        Timer.scheduledTimer(withTimeInterval:0.6,repeats:true) { [weak self] _ in self?.tick() }
        Timer.scheduledTimer(withTimeInterval:0.045,repeats:true) { [weak self] _ in self?.pollControls() }
        Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in self?.syncSettings() }
        tick()
        syncSettings()
    }
    private func setUpMenus() {
        let appMenu = NSMenuItem(title: appName, action: nil, keyEquivalent: "")
        appMenu.submenu = makeMenu(shortcuts: true)
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenu)
        NSApp.mainMenu = mainMenu

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "BB Creator"
        item.button?.toolTip = appName
        item.menu = makeMenu(shortcuts: false)
        statusItem = item
    }

    private func makeMenu(shortcuts: Bool) -> NSMenu {
        let menu = NSMenu(title: appName)
        let window = NSMenuItem(title: "Окно моста", action: #selector(showMainWindow), keyEquivalent: "")
        let settings = NSMenuItem(title: "Настройки…", action: #selector(showSettings),
                                  keyEquivalent: shortcuts ? "," : "")
        let test = NSMenuItem(title: "Проверить подсветку", action: #selector(testFirstKey), keyEquivalent: "")
        for item in [window, settings, test] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Завершить \(appName)", action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: shortcuts ? "q" : "")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(testFirstKey) || colorTest.isEnabled
    }

    @objc private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        do {
            let data = try loadPreferences()
            if settingsWindow == nil {
                let panel = BridgeSettingsWindow()
                panel.onApply = { [weak self] palette in
                    var data = try loadPreferences()
                    data.palette = palette
                    try savePreferences(data)
                    self?.tick()
                }
                panel.onStartCalibration = { [weak self] in self?.startCalibration() }
                panel.onSaveCalibration = { [weak self] in self?.saveCalibration() }
                panel.onCancelCalibration = { [weak self] in self?.cancelCalibration() }
                panel.onChangeLayout = { [weak self] layout in self?.writeLayout(layout) }
                panel.onChangeExtraControls = { [weak self] enabled in self?.writeLayout(.commands, controls: enabled) }
                settingsWindow = panel
            }
            updateCalibrationControls()
            settingsWindow?.open(using: data)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func updateCalibrationControls() {
        settingsWindow?.updateCalibration(available: configured && lastLayer?.index == bbLayerNumber,
                                          active: calibrating, count: calibrationKeys.count,
                                          layout: padLayout, extraControls: hasExtraControls)
    }

    private func startCalibration() {
        guard configured, lastLayer?.index == bbLayerNumber else { return }
        calibrating = true
        calibrationKeys.removeAll()
        down.removeAll()
        device?.notifications.removeAll()
        testStarted = nil
        updateCalibrationControls()
    }

    private func saveCalibration() {
        guard calibrating, configured, lastLayer?.index == bbLayerNumber, !calibrationKeys.isEmpty else { return }
        do {
            try applyCalibration()
            settingsWindow?.showStatus("Порядок сохранён")
        } catch {
            settingsWindow?.showStatus(error.localizedDescription)
        }
    }

    private func applyCalibration() throws {
        var settings = try loadPreferences()
        settings.calibrate(prefix: calibrationKeys)
        try savePreferences(settings)
        cancelCalibration()
        tick()
    }

    private func cancelCalibration() {
        guard calibrating else { return }
        calibrating = false
        calibrationKeys.removeAll()
        down.removeAll()
        device?.notifications.removeAll()
        lastRGB = nil
        updateCalibrationControls()
    }

    func disconnect(_ error: Error) {
        device = nil; configured = false; lastLayer = nil; lastRGB = nil
        hasExtraControls = false
        hardwareControls.reset()
        cancelCalibration()
        updateCalibrationControls()
        down.removeAll(); lastIDs.removeAll(); action.isEnabled = false; colorTest.isEnabled = false
        testStarted = nil; nextList = .distantPast; pins = []
        status.stringValue = error.localizedDescription
        report(error.localizedDescription)
        nextConnect = Date().addingTimeInterval(4)
    }
    @objc func testFirstKey() {
        guard configured, !calibrating, !tickBusy, lastLayer?.index == bbLayerNumber, !pins.isEmpty else { return }
        testStarted = Date()
        lastRGB = nil
        tick()
    }
    @objc func configure() {
        guard !configured else { return }
        writeLayout(.chats)
    }

    private func writeLayout(_ requested: PadLayout, controls: Bool? = nil) {
        layoutWriteError = nil
        guard let pad = device, let layer = lastLayer, layer.index == bbLayerNumber,
              !calibrating, !tickBusy else { return }
        tickBusy = true; defer { tickBusy = false }
        do {
            let raw = try pad.keymap()
            let update = try projectMap(raw, activeProfileIndex: layer.profile, layout: requested, controls: controls)
            let planned = update.data
            try backup(raw)
            guard try pad.keymap() == raw, try pad.layer() == layer else { throw Failure("Перед записью изменились карта или слой.") }
            _ = try pad.rpc("fs.write", ["file":"keymap.json","data":String(decoding:planned,as:UTF8.self)])
            guard try same(pad.keymap(),planned) else { throw Failure("Карта после записи отличается от ожидаемой. Работа остановлена.") }
            padLayout = requested
            hasExtraControls = update.controls
            hardwareControls.reset()
            configured = true
            action.isEnabled = false
            testStarted = nil
            lastRGB = nil
            nextList = .distantPast
            down.removeAll()
            pad.notifications.removeAll()
            updateCalibrationControls()
            message = "Карта считана обратно и проверена."
            settingsWindow?.showStatus("Раскладка сохранена")
        } catch {
            layoutWriteError = error
            settingsWindow?.showStatus(error.localizedDescription)
            disconnect(error)
        }
    }

    private func syncSettings() {
        guard !tickBusy else { return }
        settingsLink.update({
            let current = (try? loadPreferences()) ?? .defaults
            let palette = Dictionary(uniqueKeysWithValues: LightState.allCases.map { state -> (String, Object) in
                let style = current.style(for: state)
                return (state.rawValue, ["color":style.color,"brightness":style.brightness])
            })
            return ["connected":self.device != nil,"onBBLayer":self.lastLayer?.index == bbLayerNumber,
                    "configured":self.configured,"commands":self.padLayout == .commands,"extraControls":self.hasExtraControls,
                    "calibrating":self.calibrating,"captured":self.calibrationKeys.count,
                    "slots":self.padLayout.chatSlots.count,"canTest":self.colorTest.isEnabled,"palette":palette]
        }, handle: handleSettingsRequest)
    }

    private func handleSettingsRequest(_ request: Object) throws -> String {
        if request["action"] as? String == "palette" {
            guard let data = request["palette"] else { throw Failure("Нет настроек подсветки.") }
            var current = try loadPreferences()
            current.palette = try JSONDecoder().decode([String: LightStyle].self, from: dataOf(data))
            try savePreferences(current)
            lastRGB = nil
            return "saved"
        }
        guard device != nil, lastLayer?.index == bbLayerNumber else { throw Failure("Переключите микропад на слой BB.") }
        switch request["action"] as? String {
        case "chats", "commands", "extra-on", "extra-off":
            guard !calibrating else { throw Failure("Сначала завершите калибровку.") }
            switch request["action"] as? String {
            case "chats": writeLayout(.chats)
            case "commands": writeLayout(.commands)
            case "extra-on", "extra-off":
                guard configured, padLayout == .commands else { throw Failure("Сначала включите команды BB.") }
                writeLayout(.commands, controls: request["action"] as? String == "extra-on")
            default: break
            }
            if let layoutWriteError { throw layoutWriteError }
            return "saved"
        case "calibrate":
            guard configured, !calibrating else { throw Failure("Сначала настройте слой BB.") }
            startCalibration()
        case "save-order":
            guard calibrating, !calibrationKeys.isEmpty else { throw Failure("Нажмите хотя бы одну клавишу чата.") }
            try applyCalibration()
            return "saved"
        case "cancel-order": cancelCalibration()
        case "test-color":
            guard colorTest.isEnabled else { throw Failure("Для проверки закрепите хотя бы один чат.") }
            testFirstKey()
        default: throw Failure("Неизвестная настройка.")
        }
        return "ok"
    }

    private func pollControls() {
        guard !tickBusy, let pad = device, hasExtraControls,
              lastLayer?.index == bbLayerNumber, !calibrating else { return }
        for _ in 0..<8 {
            if pad.pump(0.0004) != .handledSource { break }
        }
        hardwareControls.receive(&pad.notifications, cancelKey: keyOrder.first) { [weak self] in
            self?.showSettings()
        }
    }

    func tick() {
        guard !tickBusy else { return }
        tickBusy = true; defer { tickBusy = false }
        do {
            if device == nil {
                guard Date() >= nextConnect else { return }
                device = try Pad()
            }
            guard let pad = device else { return }
            let layer = try pad.layer()
            if layer.profile != lastLayer?.profile {
                let map = try pad.keymap()
                let planned = try projectMap(map, activeProfileIndex: layer.profile)
                configured = planned.installed != nil
                padLayout = planned.installed ?? .chats
                hasExtraControls = planned.controls
            }
            if layer != lastLayer {
                lastIDs = []; lastRGB = nil; down.removeAll(); pad.notifications.removeAll()
                keyOrder.removeAll()
                lastLayer = layer
                hardwareControls.reset()
                cancelCalibration()
                testStarted = nil; message = ""
                report("profile=\(layer.profile) layer=\(layer.index) configured=\(configured)")
            }
            let onBBLayer = layer.index == bbLayerNumber
            action.isEnabled = !configured && onBBLayer
            colorTest.isEnabled = configured && !calibrating && onBBLayer && !pins.isEmpty
            updateCalibrationControls()
            let state = configured ? "Карта BB проверена." : "Режим чтения."
            status.stringValue = "\(pad.name) · профиль \(layer.profile), слой \(layer.index)\n\(state) \(message)"
            guard onBBLayer else { pad.notifications.removeAll(); list.stringValue = ""; return }
            guard configured else {
                list.stringValue = "Активен слой BB. Раскладка готова к записи."
                return
            }
            let settings = try loadPreferences()
            let order = settings.slots.filter(padLayout.chatSlots.contains)
            if order != keyOrder {
                keyOrder = order
                down.removeAll(); pad.notifications.removeAll()
                lastRGB = nil; lastIDs.removeAll()
            }
            if calibrating {
                for (_, event) in pad.notifications {
                    guard let code = agentCode(event), let act = event["act"] as? Int else { continue }
                    if act == 1, order.contains(code), !calibrationKeys.contains(code) {
                        calibrationKeys.append(code)
                    }
                }
                pad.notifications.removeAll()
                updateCalibrationControls()
                list.stringValue = "Калибровка кнопок в окне настроек."
                return
            }
            if Date() >= nextList {
                nextList = Date().addingTimeInterval(2)
                do {
                    pins = Array(try ThreadRow.ordered(bb(["list"])).prefix(order.count))
                    completionLights.observe(pins)
                }
                catch { pins = []; lastIDs = []; lastRGB = nil; throw error }
            }
            let ids = pins.map(\.id)
            var lighting: [Object] = order.enumerated().map { i, code in
                let (color,brightness,effect) = i < pins.count ? completionLights.light(for: pins[i], using: settings) : (0,0.0,0)
                return ["id":code,"c":color,"b":brightness,"e":effect,"s":0.5,"sk":0,"sa":0]
            }
            if padLayout == .commands {
                lighting += (12...17).map { ["id":$0, "c":0, "b":0, "e":0] }
            }
            if hasExtraControls && hardwareControls.cancelLit, !order.isEmpty {
                lighting[0]["c"] = 0xff2244
                lighting[0]["b"] = 0.7
                lighting[0]["e"] = 1
            }
            if let start = testStarted {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed < 12 && !pins.isEmpty {
                    let state: LightState
                    switch elapsed {
                    case ..<4: state = .active
                    case ..<8: state = .awaitingReply
                    default: state = .completed
                    }
                    let (color, brightness, effect) = settings.light(for: state, effect: state == .active ? 4 : 1)
                    lighting[0]["c"] = color
                    lighting[0]["b"] = brightness
                    lighting[0]["e"] = effect
                    message = "Тест первой кнопки · \(state.title)"
                } else {
                    testStarted = nil; message = "Тест цвета окончен."
                }
            }
            if hasExtraControls {
                hardwareControls.receive(&pad.notifications, cancelKey: order.first) { self.showSettings() }
            }
            let rgb = try dataOf(lighting)
            if rgb != lastRGB || ids != lastIDs {
                guard try pad.layer() == layer else { return }
                let ack = try pad.rpc("v.oai.thstatus",lighting) as? Object
                guard ack?["ok"] as? Int == 1 else { throw Failure("Устройство не подтвердило команду RGB") }
                if ids != lastIDs { pad.notifications.removeAll() }
                lastRGB = rgb; lastIDs = ids
            }
            let events = pad.notifications; pad.notifications.removeAll()
            for (_,event) in events {
                guard let code = agentCode(event), let i = order.firstIndex(of: code),
                      let act = event["act"] as? Int else { continue }
                if act == 0 { down.remove(code); continue }
                guard act == 1, down.insert(code).inserted, i < lastIDs.count else { continue }
                let fresh = try ThreadRow.ordered(bb(["list"]))
                guard i < fresh.count, fresh[i].id == lastIDs[i], try pad.layer() == layer else { continue }
                _ = try bb(["open",lastIDs[i]])
                completionLights.acknowledge(fresh[i])
                report("BB open acknowledged key=AG\(code) id=\(lastIDs[i])")
                message = "Кнопка \(i + 1) → \(fresh[i].title ?? lastIDs[i])"
            }
            list.stringValue = pins.enumerated().map { "\($0.offset+1). \($0.element.title ?? $0.element.id)" }.joined(separator:"\n")
        } catch { disconnect(error) }
    }
}

func agentCode(_ event: Object) -> Int? {
    guard let key = event["k"] as? String,
          let code = Int(key.dropFirst(2)), (6...18).contains(code),
          key == String(format: "AG%02d", code) else { return nil }
    return code
}
func runCLI() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    switch args.first {
    case "--probe":
        print("\(appName) · Input Monitoring \(accessState())")
        let p = try Pad(), l = try p.layer()
        let raw = try p.keymap()
        print("shared open OK, profile \(l.profile), layer \(l.index), keymap SHA-256 \(digest(raw))")
    case "--plan":
        guard args.count > 1 else { throw Failure("Укажите путь к копии keymap.json после --plan.") }
        let requested: PadLayout? = args.contains("--commands") ? .commands
            : args.contains("--all-chats") ? .chats : nil
        let controls: Bool? = args.contains("--controls") ? true : args.contains("--no-controls") ? false : nil
        let mapped = try projectMap(Data(contentsOf: URL(fileURLWithPath: args[1])), layout: requested, controls: controls).data
        print(String(decoding:mapped,as:UTF8.self))
    case "--preview-pins":
        let input = args.dropFirst().first { !$0.hasPrefix("--") }
        let data = try input.map { try Data(contentsOf: URL(fileURLWithPath: $0)) } ?? bb(["list"])
        let settings = try loadPreferences()
        let layout: PadLayout = args.contains("--commands") ? .commands : .chats
        let order = settings.slots.filter(layout.chatSlots.contains)
        for (code, pin) in zip(order, try ThreadRow.ordered(data)) {
            print(String(format:"AG%02d #%06x",code,pin.light(using: settings).0),pin.title ?? pin.id)
        }
    default: throw Failure("Неизвестный режим")
    }
}
if CommandLine.arguments.dropFirst().first?.hasPrefix("--") == true {
    do { try runCLI() } catch { fputs("\(error.localizedDescription)\n",stderr); exit(1) }
} else {
    let app = NSApplication.shared, controller = Controller()
    app.setActivationPolicy(.regular); app.delegate = controller; app.run()
}
