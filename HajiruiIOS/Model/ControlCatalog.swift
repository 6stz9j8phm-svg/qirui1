import Foundation

/// 车控指令目录：直接读 APK 里的 assets/control_catalog.json（原样搬过来）
struct ControlCatalog {
    struct Field: Identifiable {
        var id: String { name }
        var name: String
        var type: String          // string | integer
        var required: Bool
        var allowedValues: [String]

        var isNumber: Bool { type == "integer" }
    }

    struct Control: Identifiable {
        var id: String { key }
        var key: String
        var label: String
        var category: String
        var path: String
        var dangerous: Bool
        var constants: [String: String]
        var fields: [Field]
    }

    struct Category: Identifiable {
        var id: String { key }
        var key: String
        var label: String
        var symbol: String
    }

    static let categories: [Category] = [
        Category(key: "energy", label: "能量", symbol: "bolt.fill"),
        Category(key: "body", label: "车身", symbol: "car.fill"),
        Category(key: "cabin", label: "座舱", symbol: "thermometer.medium"),
        Category(key: "assist", label: "辅助", symbol: "light.max")
    ]

    static func symbol(_ key: String) -> String {
        categories.first { $0.key == key }?.symbol ?? "slider.horizontal.3"
    }

    private static var cached: [Control]?

    static func all() -> [Control] {
        if let cached = cached { return cached }
        guard let url = Bundle.main.url(forResource: "control_catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controls = root["controls"] as? [String: Any] else { return [] }

        let list: [Control] = controls.map { key, value in
            let dict = value as? [String: Any] ?? [:]
            let fieldsDict = dict["fields"] as? [String: Any] ?? [:]
            let fields: [Field] = fieldsDict.map { fname, fvalue in
                let fd = fvalue as? [String: Any] ?? [:]
                return Field(name: fname,
                             type: fd["type"] as? String ?? "string",
                             required: fd["required"] as? Bool ?? false,
                             allowedValues: fd["allowedValues"] as? [String] ?? [])
            }.sorted { $0.name < $1.name }

            return Control(key: key,
                           label: dict["label"] as? String ?? key,
                           category: dict["category"] as? String ?? "other",
                           path: dict["path"] as? String ?? "",
                           dangerous: dict["dangerous"] as? Bool ?? false,
                           constants: dict["constants"] as? [String: String] ?? [:],
                           fields: fields)
        }.sorted { $0.label < $1.label }

        cached = list
        return list
    }

    static func controls(in category: String) -> [Control] {
        all().filter { $0.category == category }
    }
}
