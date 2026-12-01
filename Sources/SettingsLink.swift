import Foundation

final class SettingsLink {
    private let requests = folder.appendingPathComponent("settings-request.json")
    private let state = folder.appendingPathComponent("bridge-state.json")
    private var lastRequest: String?
    private var result: String?

    init() {
        if let data = try? Data(contentsOf: state), let value = try? objectOf(data), let ack = value["request"] as? Object {
            lastRequest = ack["id"] as? String
            result = ack["result"] as? String
        }
    }

    func update(_ snapshot: () -> Object, handle: (Object) throws -> String) {
        if let data = try? Data(contentsOf: requests), let request = try? objectOf(data),
           let id = request["id"] as? String, UUID(uuidString: id) != nil, id != lastRequest,
           let time = request["at"] as? Double, abs(time - Date().timeIntervalSince1970 * 1000) < 10_000 {
            lastRequest = id
            do { result = try handle(request) }
            catch { result = error.localizedDescription }
        }
        var value = snapshot()
        value["at"] = Date().timeIntervalSince1970 * 1000
        if let lastRequest, let result { value["request"] = ["id":lastRequest, "result":result] }
        if let data = try? dataOf(value) {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: state, options:.atomic)
        }
    }
}
