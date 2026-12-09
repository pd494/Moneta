import Foundation

struct ContentLine: Sendable, Hashable {
    let raw: String
    let name: String
    let parameters: [String: String]
    let value: String

    init?(_ line: String) {
        var segments: [String] = []
        var current = ""
        var inQuotes = false
        var valueStart: String.Index?
        for index in line.indices {
            let character = line[index]
            if character == "\"" {
                inQuotes.toggle()
                current.append(character)
            } else if !inQuotes, character == ";" {
                segments.append(current)
                current = ""
            } else if !inQuotes, character == ":" {
                valueStart = line.index(after: index)
                break
            } else {
                current.append(character)
            }
        }
        segments.append(current)
        guard let valueStart, !segments[0].isEmpty else { return nil }
        var parameters: [String: String] = [:]
        for segment in segments.dropFirst() {
            let pair = segment.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            parameters[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        raw = line
        name = segments[0].uppercased()
        self.parameters = parameters
        value = String(line[valueStart...])
    }

    var text: String { ICSText.unescape(value) }
}

enum ICSText {
    private static let foldLimit = 75

    static func unfold(_ text: String) -> [String] {
        var body = text
        if body.unicodeScalars.first == "\u{FEFF}" { body = String(body.unicodeScalars.dropFirst()) }
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for piece in normalized.split(separator: "\n", omittingEmptySubsequences: true) {
            if piece.first == " " || piece.first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += piece.dropFirst()
            } else {
                lines.append(String(piece))
            }
        }
        return lines
    }

    static func fold(_ line: String) -> [String] {
        var lines: [String] = []
        var current = ""
        var octets = 0
        for scalar in line.unicodeScalars {
            let width = UTF8.width(scalar)
            if octets + width > foldLimit {
                lines.append(current)
                current = " "
                octets = 1
            }
            current.unicodeScalars.append(scalar)
            octets += width
        }
        lines.append(current)
        return lines
    }

    static func escape(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var result = ""
        for character in normalized {
            switch character {
            case "\\": result += "\\\\"
            case ";": result += "\\;"
            case ",": result += "\\,"
            case "\n": result += "\\n"
            default: result.append(character)
            }
        }
        return result
    }

    static func unescape(_ text: String) -> String {
        var result = ""
        var escaping = false
        for character in text {
            if escaping {
                result.append(character == "n" || character == "N" ? "\n" : character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        if escaping { result.append("\\") }
        return result
    }
}

enum ICSDuration {
    static func seconds(_ text: String) -> Int? {
        var rest = Substring(text.uppercased())
        var sign = 1
        if let first = rest.first, first == "-" || first == "+" {
            sign = first == "-" ? -1 : 1
            rest = rest.dropFirst()
        }
        guard rest.first == "P" else { return nil }
        var total = 0
        var inTime = false
        var number = ""
        var sawUnit = false
        for character in rest.dropFirst() {
            switch character {
            case "T" where number.isEmpty: inTime = true
            case "0"..."9": number.append(character)
            default:
                guard let amount = Int(number) else { return nil }
                let unit: Int? = switch (character, inTime) {
                case ("W", false): 604_800
                case ("D", false): 86_400
                case ("H", true): 3600
                case ("M", true): 60
                case ("S", true): 1
                default: nil
                }
                guard let unit else { return nil }
                total += amount * unit
                number = ""
                sawUnit = true
            }
        }
        return number.isEmpty && sawUnit ? sign * total : nil
    }
}
