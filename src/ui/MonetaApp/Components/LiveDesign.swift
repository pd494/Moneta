import Observation
import SwiftUI
import Synchronization

let liveDesign = LiveDesign()

final class LiveDesign: Observable, Sendable {
    private enum Value {
        case color(light: Color?, dark: Color?)
        case number(Double)
    }

    private struct Entry {
        let value: Value
        let at: Double
    }

    private struct State {
        var off: Bool
        var raw: [String: String]
        var entries: [String: Entry]
        var colors: [String: Color] = [:]
        var version = 0
    }

    private static let prefix = "design."
    private static let key = "liveDesign"
    private static let offKey = "liveDesignOff"

    private let registrar = ObservationRegistrar()
    private let state: Mutex<State>

    init() {
        let raw = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        state = Mutex(State(off: UserDefaults.standard.bool(forKey: Self.offKey), raw: raw, entries: Self.entries(raw)))
    }

    var version: Int {
        registrar.access(self, keyPath: \.version)
        return state.withLock { $0.version }
    }

    var isOn: Bool {
        get {
            registrar.access(self, keyPath: \.version)
            return state.withLock { !$0.off }
        }
        set {
            guard state.withLock({ $0.off == newValue }) else { return }
            registrar.withMutation(of: self, keyPath: \.version) {
                state.withLock {
                    $0.off = !newValue
                    $0.colors = [:]
                    $0.version += 1
                }
            }
            UserDefaults.standard.set(!newValue, forKey: Self.offKey)
        }
    }

    var hasValues: Bool {
        registrar.access(self, keyPath: \.version)
        return state.withLock { !$0.entries.isEmpty }
    }

    func follow(_ settings: [String: String]) {
        let raw = settings.filter { $0.key.hasPrefix(Self.prefix) }
        guard state.withLock({ $0.raw != raw }) else { return }
        let entries = Self.entries(raw)
        registrar.withMutation(of: self, keyPath: \.version) {
            state.withLock {
                $0.raw = raw
                $0.entries = entries
                $0.colors = [:]
                $0.version += 1
            }
        }
        UserDefaults.standard.set(raw, forKey: Self.key)
    }

    func clear() {
        follow([:])
        isOn = true
    }

    func color(_ name: String, light: () -> Color, dark: () -> Color) -> Color {
        registrar.access(self, keyPath: \.version)
        let (cached, entry, version) = state.withLock { ($0.colors[name], $0.off ? nil : $0.entries[name], $0.version) }
        if let cached { return cached }
        var halves: (light: Color?, dark: Color?) = (nil, nil)
        if case .color(let light, let dark)? = entry?.value { halves = (light, dark) }
        let made = Color(light: halves.light ?? light(), dark: halves.dark ?? dark())
        return state.withLock {
            guard $0.version == version else { return made }
            if let first = $0.colors[name] { return first }
            $0.colors[name] = made
            return made
        }
    }

    func number(_ name: String, _ builtIn: Double, in range: ClosedRange<Double>) -> Double {
        guard case .number(let value)? = entry(name)?.value else { return builtIn }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    func option(_ name: String) -> (pick: Int, at: Double)? {
        let id = String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        guard let entry = entry(id), case .number(let value) = entry.value else { return nil }
        return (Int(min(max(value.rounded(), 1), 1000)) - 1, entry.at)
    }

    private func entry(_ name: String) -> Entry? {
        registrar.access(self, keyPath: \.version)
        return state.withLock { $0.off ? nil : $0.entries[name] }
    }

    private static func entries(_ raw: [String: String]) -> [String: Entry] {
        Dictionary(uniqueKeysWithValues: raw.compactMap { id, json in
            parse(json).map { (String(id.dropFirst(prefix.count)), $0) }
        })
    }

    private static func parse(_ json: String) -> Entry? {
        guard let fields = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let at = real(fields["at"]), let value = fields["value"]
        else { return nil }
        if let number = real(value) { return Entry(value: .number(number), at: at) }
        let halves = value as? [String: Any] ?? ["light": value, "dark": value]
        let light = hex(halves["light"]), dark = hex(halves["dark"])
        guard light != nil || dark != nil else { return nil }
        return Entry(value: .color(light: light, dark: dark), at: at)
    }

    private static func real(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    private static func hex(_ value: Any?) -> Color? {
        guard let text = value as? String, text.hasPrefix("#") else { return nil }
        let digits = text.dropFirst()
        guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit), let bits = UInt32(digits, radix: 16) else { return nil }
        let all = digits.count == 8 ? bits : bits << 8 | 0xFF
        return Color(.sRGB, red: Double(all >> 24) / 255, green: Double(all >> 16 & 0xFF) / 255, blue: Double(all >> 8 & 0xFF) / 255, opacity: Double(all & 0xFF) / 255)
    }
}
