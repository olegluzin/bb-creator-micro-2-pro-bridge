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
        tick()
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
                                          active: calibrating, count: calibrationKeys.count)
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
            var settings = try loadPreferences()
            settings.calibrate(prefix: calibrationKeys)
            try savePreferences(settings)
            cancelCalibration()
            settingsWindow?.showStatus("Порядок сохранён")
            tick()
        } catch {
            settingsWindow?.showStatus(error.localizedDescription)
        }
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
        guard let pad = device, let layer = lastLayer, layer.index == bbLayerNumber,
              !configured, !tickBusy else { return }
        tickBusy = true; defer { tickBusy = false }
        do {
            let raw = try pad.keymap()
            let planned = try projectMap(raw, activeProfileIndex: layer.profile)
            try backup(raw)
            guard try pad.keymap() == raw, try pad.layer() == layer else { throw Failure("Перед записью изменились карта или слой.") }
            _ = try pad.rpc("fs.write", ["file":"keymap.json","data":String(decoding:planned,as:UTF8.self)])
            guard try same(pad.keymap(),planned) else { throw Failure("Карта после записи отличается от ожидаемой. Работа остановлена.") }
            configured = true; action.isEnabled = false
            message = "Карта считана обратно и проверена."
        } catch { disconnect(error) }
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
                configured = try same(map, planned)
            }
            if layer != lastLayer {
                lastIDs = []; lastRGB = nil; down.removeAll(); pad.notifications.removeAll()
                keyOrder.removeAll()
                lastLayer = layer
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
            let order = settings.slots
            if order != keyOrder {
                keyOrder = order
                down.removeAll(); pad.notifications.removeAll()
                lastRGB = nil; lastIDs.removeAll()
            }
            if calibrating {
                for (_, event) in pad.notifications {
                    guard let code = agentCode(event), let act = event["act"] as? Int else { continue }
                    if act == 1, !calibrationKeys.contains(code) {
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
                    pins = Array(try ThreadRow.ordered(bb(["list"])).prefix(12))
                    completionLights.observe(pins)
                }
                catch { pins = []; lastIDs = []; lastRGB = nil; throw error }
            }
            let ids = pins.map(\.id)
            var lighting: [Object] = order.enumerated().map { i, code in
                let (color,brightness,effect) = i < pins.count ? completionLights.light(for: pins[i], using: settings) : (0,0.0,0)
                return ["id":code,"c":color,"b":brightness,"e":effect,"s":0.5,"sk":0,"sa":0]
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
          let code = Int(key.dropFirst(2)), (6...17).contains(code),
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
        let mapped = try projectMap(Data(contentsOf: URL(fileURLWithPath: args[1])))
        print(String(decoding:mapped,as:UTF8.self))
    case "--preview-pins":
        let data = args.count > 1 ? try Data(contentsOf:URL(fileURLWithPath:args[1])) : try bb(["list"])
        let settings = try loadPreferences()
        for (code, pin) in zip(settings.slots, try ThreadRow.ordered(data)) {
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
