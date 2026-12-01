import Foundation

enum PadLayout {
    case chats, commands

    var keymap: [[String]] {
        let upper = [["KV_OAI_AG07", "KV_OAI_AG06"],
                     ["KV_OAI_AG08", "KV_OAI_AG09", "KV_OAI_AG10", "KV_OAI_AG11"]]
        switch self {
        case .chats:
            return upper + [["KV_OAI_AG12", "KV_OAI_AG13", "KV_OAI_AG14", "KV_OAI_AG15"],
                            ["KV_OAI_AG16", "KC_NONE", "KV_OAI_AG17"]]
        case .commands:
            return upper + [["KC_F13", "KC_F14", "KC_F15", "KC_F16"],
                            ["KC_F17", "KC_NONE", "KC_F18"]]
        }
    }

    var chatSlots: ClosedRange<Int> { self == .commands ? 6...11 : 6...17 }
}

struct LightStyle: Codable, Equatable {
    let color: Int
    let brightness: Double
}

enum LightState: String, CaseIterable {
    case occupied, active, awaitingReply, completed, error, awaitingHost

    var title: String {
        switch self {
        case .occupied: return "Закреплённый чат"
        case .active: return "Агент работает"
        case .awaitingReply: return "Ждёт ответа"
        case .completed: return "Новый результат"
        case .error: return "Ошибка"
        case .awaitingHost: return "Ждёт компьютер"
        }
    }

    var standard: LightStyle {
        switch self {
        case .occupied: return LightStyle(color: 0xf4f4f4, brightness: 0.55)
        case .active: return LightStyle(color: 0x008cff, brightness: 0.8)
        case .awaitingReply: return LightStyle(color: 0xffa000, brightness: 0.85)
        case .completed: return LightStyle(color: 0x23d160, brightness: 0.8)
        case .error: return LightStyle(color: 0xff2244, brightness: 0.7)
        case .awaitingHost: return LightStyle(color: 0xb070db, brightness: 0.5)
        }
    }
}

struct BridgePreferences: Codable, Equatable {
    var slots: [Int]
    var palette: [String: LightStyle]?

    static let defaultSlots = Array(6...17)
    static let defaults = Self(slots: [7, 6] + Array(8...17), palette: nil)

    static func load(from url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return defaults }
        let settings = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try settings.validate()
        return settings
    }

    func save(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    private func validate() throws {
        guard slots.sorted() == Self.defaultSlots else {
            throw Failure("Порядок кнопок должен содержать каждый слот AG06–AG17 ровно один раз.")
        }
        guard palette?.values.allSatisfy({
            (0...0xffffff).contains($0.color) && (0...1).contains($0.brightness)
        }) ?? true else { throw Failure("Проверьте цвет и яркость подсветки.") }
    }

    func style(for state: LightState) -> LightStyle {
        palette?[state.rawValue] ?? state.standard
    }

    func light(for state: LightState, effect: Int = 1, brightnessFactor: Double = 1) -> (Int, Double, Int) {
        let style = style(for: state)
        return (style.color, style.brightness * brightnessFactor, effect)
    }

    mutating func calibrate(prefix: [Int]) {
        let measured = Set(prefix)
        slots = prefix + slots.filter { !measured.contains($0) }
    }
}
let bbLayerNumber = 2

enum ExtraControls {
    static let encoder = [["KV_OAI_AG12", "KV_OAI_AG13", "KV_OAI_AG14"]]
    static let emptyEncoder = [["KC_NONE", "KC_NONE", "KC_NONE"]]
    static let joystick: Object = ["type":"RADIAL", "sectors": [
        ["a1":0.125, "a2":0.375, "k":"KV_OAI_AG15"], // up
        ["a1":0.375, "a2":0.625, "k":"KV_OAI_AG16"], // left
        ["a1":0.625, "a2":0.875, "k":"KV_OAI_AG17"], // down
        ["a1":0.875, "a2":0.125, "k":"KV_OAI_AG18"], // right
    ]]
    static let standardJoystick: Object = ["type":"RADIAL", "sectors": [
        ["a1":0.1875, "a2":0.3125, "k":"KI_X"],
        ["a1":0.3125, "a2":0.1875, "k":"KC_NONE"],
    ]]
    static let codes = (12...18).map { String(format:"KV_OAI_AG%02d", $0) }
}

func projectMap(_ raw: Data, activeProfileIndex: Int? = nil, layout requested: PadLayout? = nil,
                controls requestedControls: Bool? = nil)
    throws -> (data: Data, installed: PadLayout?, controls: Bool) {
    var root = try objectOf(raw)
    guard var profiles = root["profiles"] as? [Object],
          let activeProfileID = root["activeProfileId"] as? Int,
          let i = profiles.firstIndex(where: { $0["id"] as? Int == activeProfileID }),
          activeProfileIndex == nil || activeProfileIndex == i,
          var layers = profiles[i]["layers"] as? [Object], layers.count >= bbLayerNumber,
          var layout = layers[bbLayerNumber - 1]["layout"] as? Object,
          let old = layout["keymap"] as? [[String]], old.map(\.count) == [2, 4, 4, 3]
    else { throw Failure("Для BB нужен второй слой с пустыми клавишами в активном профиле Input.") }

    let installed: PadLayout?
    switch old {
    case PadLayout.chats.keymap: installed = .chats
    case PadLayout.commands.keymap: installed = .commands
    default:
        guard old.joined().allSatisfy({ $0 == "KC_NONE" }) else {
            throw Failure("Второй слой уже занят другой раскладкой.")
        }
        installed = nil
    }
    let desired = (requested ?? installed ?? .chats).keymap
    let layer = bbLayerNumber - 1
    let currentControls = layout["encoders"] as? [[String]] == ExtraControls.encoder
        && NSDictionary(dictionary: layout["joystick"] as? Object ?? [:]) == NSDictionary(dictionary: ExtraControls.joystick)
    let controls = desired == PadLayout.commands.keymap && (requestedControls ?? currentControls)
    if controls && !currentControls {
        guard layout["encoders"] as? [[String]] == ExtraControls.emptyEncoder,
              NSDictionary(dictionary: layout["joystick"] as? Object ?? [:]) == NSDictionary(dictionary: ExtraControls.standardJoystick)
        else { throw Failure("На слое BB уже настроено колёсико или джойстик.") }
    }
    // Compare new assignments with controls and layers that will survive the change.
    layout.removeValue(forKey:"keymap")
    if controls || currentControls {
        layout.removeValue(forKey:"encoders")
        layout.removeValue(forKey:"joystick")
    }
    layers[layer]["layout"] = layout; profiles[i]["layers"] = layers; root["profiles"] = profiles
    let other = String(decoding: try dataOf(root), as: UTF8.self)
    for key in Array(desired.joined()) + (controls ? ExtraControls.codes : []) where key != "KC_NONE" {
        guard !other.contains("\"\(key)\"") else { throw Failure("Код \(key) уже занят") }
    }
    if controls || currentControls {
        layout["encoders"] = controls ? ExtraControls.encoder : ExtraControls.emptyEncoder
        layout["joystick"] = controls ? ExtraControls.joystick : ExtraControls.standardJoystick
    }
    layout["keymap"] = desired; layers[layer]["layout"] = layout; profiles[i]["layers"] = layers
    root["profiles"] = profiles
    return (try dataOf(root), installed, controls)
}
struct ThreadRow: Decodable {
    struct Runtime: Decodable { let displayStatus: String }
    let id: String, title: String?, pinnedAt: Double?, pinSortKey: String?, createdAt: Double
    let runtime: Runtime?, hasPendingInteraction: Bool?
    let lastReadAt: Double?, latestAttentionAt: Double?
    static func ordered(_ data: Data) throws -> [Self] {
        try JSONDecoder().decode([Self].self, from:data).filter { $0.pinnedAt != nil }.sorted { a,b in
            if let x = a.pinSortKey, let y = b.pinSortKey, x != y { return x < y }
            if a.pinnedAt != b.pinnedAt { return a.pinnedAt! > b.pinnedAt! }
            if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            return a.id < b.id
        }
    }
    func light(using settings: BridgePreferences = .defaults,
               completed: Bool = false, acknowledgedAttention: Double = 0) -> (Int, Double, Int) {
        if hasPendingInteraction == true { return settings.light(for: .awaitingReply) }
        switch runtime?.displayStatus {
        case "active": return settings.light(for: .active, effect: 4)
        case "starting", "provisioning", "pending", "stopping":
            return settings.light(for: .active, effect: 6, brightnessFactor: 0.5625)
        case "error": return settings.light(for: .error)
        case "waiting-for-host": return settings.light(for: .awaitingHost)
        case "idle" where completed || (latestAttentionAt ?? 0) > max(lastReadAt ?? 0, acknowledgedAttention):
            return settings.light(for: .completed)
        default: return settings.light(for: .occupied)
        }
    }
}

struct CompletionLights {
    private var active = Set<String>()
    private var completed = Set<String>()
    private var acknowledged = [String: Double]()

    mutating func observe(_ threads: [ThreadRow]) {
        let idle = Set(threads.filter {
            $0.runtime?.displayStatus == "idle" && $0.hasPendingInteraction != true
        }.map(\.id))
        completed.formIntersection(idle)
        completed.formUnion(active.intersection(idle))
        active = Set(threads.filter { $0.runtime?.displayStatus == "active" }.map(\.id))
        let current = Set(threads.map(\.id))
        acknowledged = acknowledged.filter { current.contains($0.key) }
    }

    mutating func acknowledge(_ thread: ThreadRow) {
        completed.remove(thread.id)
        acknowledged[thread.id] = thread.latestAttentionAt
    }

    func light(for thread: ThreadRow, using settings: BridgePreferences = .defaults) -> (Int, Double, Int) {
        thread.light(using: settings, completed: completed.contains(thread.id),
                     acknowledgedAttention: acknowledged[thread.id] ?? 0)
    }
}
func bb(_ args: [String]) throws -> Data {
    let p = Process(), output = Pipe()
    let environment = ProcessInfo.processInfo.environment
    let defaultCLI = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".bb/bin/bb").path
    let searchPath = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/bb" }
    let candidates = environment["BB_CLI"].map { [$0] }
        ?? [defaultCLI, "/opt/homebrew/bin/bb", "/usr/local/bin/bb"] + searchPath
    guard let executable = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
        throw Failure("Команда bb не найдена. Установите BB CLI перед запуском моста.")
    }
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = ["thread"] + args + ["--json"]
    p.standardOutput = output
    try p.run()
    // Drain the pipe while the CLI runs. The deadline also covers a stalled daemon.
    let timeout = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline:.now()+6, execute:timeout)
    defer { timeout.cancel() }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0, (try? objectOf(data))?["ok"] as? Bool != false else {
        throw Failure("Ошибка bb thread \(args.first ?? "")")
    }
    return data
}
