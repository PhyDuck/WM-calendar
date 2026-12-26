import Foundation

/// 账本：每条记录一个 JSON 文件，存在 App 自己的目录里，格式与电脑独立版的 data 文件夹相同
struct LedgerStore {
    let directory: URL

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func standard() throws -> LedgerStore {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try LedgerStore(directory: base.appendingPathComponent("Ledger", isDirectory: true))
    }

    static func isValid(name: String) -> Bool {
        name.range(of: "\\A(?:products|navs|meta|market)__[A-Za-z0-9_.\\-]{1,60}\\z", options: .regularExpression) != nil
    }

    private func file(_ name: String) throws -> URL {
        guard Self.isValid(name: name) else { throw LedgerError("记录名称不对") }
        return directory.appendingPathComponent(name + ".json")
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// 整个账本拼成一个 JSON：{"products__xxx": {...}, ...}
    func allJSON() throws -> String {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var parts: [String] = []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "json" {
            let name = url.deletingPathExtension().lastPathComponent
            guard Self.isValid(name: name) else { continue }
            let data = try Data(contentsOf: url)
            // 坏掉的单个文件跳过，不影响其他记录
            guard Self.object(data) != nil, let text = String(data: data, encoding: .utf8) else { continue }
            parts.append("\"\(name)\":\(text)")
        }
        return "{" + parts.joined(separator: ",") + "}"
    }

    func put(name: String, json: String) throws {
        let url = try file(name)
        let data = Data(json.utf8)
        guard Self.object(data) != nil else { throw LedgerError("内容不对，没有保存") }
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    func delete(name: String) throws {
        let url = try file(name)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: 备份

    func backup() throws -> Data {
        let time = ISO8601DateFormatter().string(from: Date())
        return Data("{\"app\":\"WM-calendar\",\"version\":1,\"at\":\"\(time)\",\"docs\":\(try allJSON())}".utf8)
    }

    /// 认两种文件：本 App 导出的备份，或电脑独立版 data 文件夹里的单条记录
    static func parse(fileName: String, data: Data) throws -> [String: String] {
        var data = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = Data(data.dropFirst(3)) }
        guard let root = object(data) else { throw LedgerError("「\(fileName)」不是账本文件") }
        let single = (fileName as NSString).deletingPathExtension
        let docs: [String: Any]
        if let d = root["docs"] as? [String: Any] {
            docs = d
        } else if isValid(name: single) {
            docs = [single: root]
        } else {
            docs = root
        }
        var out: [String: String] = [:]
        for (name, value) in docs {
            guard isValid(name: name), let dict = value as? [String: Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
                  let text = String(data: bytes, encoding: .utf8) else { continue }
            out[name] = text
        }
        guard !out.isEmpty else { throw LedgerError("「\(fileName)」里没有账本记录") }
        return out
    }
}
