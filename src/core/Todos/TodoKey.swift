import CryptoKit
import Foundation

struct TodoKey: Sendable {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let lookalikes: [Character: Character] = ["O": "0", "I": "1", "L": "1"]
    private static let secretBytes = 20
    private static let bitsPerCharacter = 5
    private static let charactersPerGroup = 4
    private static let block = 64

    let id: String
    let code: String
    private let key: SymmetricKey

    init() {
        self.init(secret: SymmetricKey(size: SymmetricKeySize(bitCount: Self.secretBytes * 8)).withUnsafeBytes { Data($0) })
    }

    init?(code: String) {
        let values = code.uppercased().filter { $0.isLetter || $0.isNumber }.map { Self.alphabet.firstIndex(of: Self.lookalikes[$0] ?? $0) }
        guard values.count * Self.bitsPerCharacter == Self.secretBytes * 8 else { return nil }
        var secret = Data(), held = 0, bits = 0
        for value in values {
            guard let value else { return nil }
            held = held << Self.bitsPerCharacter | value
            bits += Self.bitsPerCharacter
            if bits >= 8 {
                bits -= 8
                secret.append(UInt8(held >> bits))
                held &= 1 << bits - 1
            }
        }
        self.init(secret: secret)
    }

    private init(secret: Data) {
        let material = SymmetricKey(data: secret)
        key = Self.derived(from: material, for: "moneta to-do fields", bytes: 32)
        id = Self.derived(from: material, for: "moneta to-do key id", bytes: 16).withUnsafeBytes { Data($0).hex }
        code = Self.code(of: secret)
    }

    func lock(_ value: JSON, at place: String) throws -> JSON {
        var text = try JSONEncoder().encode(value)
        text.append(Data(repeating: UInt8(ascii: " "), count: (Self.block - text.count % Self.block) % Self.block))
        let box = try AES.GCM.seal(text, using: key, authenticating: Data(place.utf8))
        return ["locked": .string(box.combined!.base64EncodedString())]
    }

    func unlock(_ value: JSON, at place: String) throws -> JSON {
        guard let locked = value["locked"]?.string else { return value }
        guard let sealed = Data(base64Encoded: locked) else { throw HTTPError(502, "\(place) is not base64") }
        let text = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(place.utf8))
        return try JSONDecoder().decode(JSON.self, from: text)
    }

    private static func derived(from secret: SymmetricKey, for purpose: String, bytes: Int) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: secret, info: Data(purpose.utf8), outputByteCount: bytes)
    }

    private static func code(of secret: Data) -> String {
        var code = "", held = 0, bits = 0, count = 0
        for byte in secret {
            held = held << 8 | Int(byte)
            bits += 8
            while bits >= bitsPerCharacter {
                bits -= bitsPerCharacter
                if count > 0, count % charactersPerGroup == 0 { code.append("-") }
                code.append(alphabet[held >> bits])
                count += 1
                held &= 1 << bits - 1
            }
        }
        return code
    }
}
