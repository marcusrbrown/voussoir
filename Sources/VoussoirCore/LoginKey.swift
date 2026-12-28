import CommonCrypto
import Foundation
import SQLite3
import Security

/// Chromium encrypts cookies, passwords and card numbers with a key made from a secret in the Keychain: "v10", then
/// AES-128-CBC.
public struct LoginKey: Equatable, Sendable {
    /// Chromium's mock Keychain, for unsigned builds. Its secret is public, so it protects nothing.
    public static let mock = LoginKey(secret: "mock_password")

    private static let prefix = Data("v10".utf8)
    private static let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
    private let bytes: [UInt8]

    public init(secret: String) {
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.utf8.count, salt, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        precondition(status == kCCSuccess)
        bytes = key
    }

    public func encrypt(_ plain: Data) -> Data {
        let padding = kCCBlockSizeAES128 - plain.count % kCCBlockSizeAES128
        return Self.prefix + crypt(kCCEncrypt, plain + Data(repeating: UInt8(padding), count: padding))
    }

    /// Nil for another key's value. The padding gives a wrong key away, except about once in 256.
    public func decrypt(_ value: Data) -> Data? {
        let body = Data(value.dropFirst(Self.prefix.count))
        guard value.starts(with: Self.prefix), !body.isEmpty, body.count % kCCBlockSizeAES128 == 0 else { return nil }
        let padded = crypt(kCCDecrypt, body)
        guard let padding = padded.last, (1...UInt8(kCCBlockSizeAES128)).contains(padding),
              padded.suffix(Int(padding)).allSatisfy({ $0 == padding }) else { return nil }
        return Data(padded.dropLast(Int(padding)))
    }

    private func crypt(_ operation: Int, _ input: Data) -> Data {
        var output = [UInt8](repeating: 0, count: input.count)
        var written = 0
        let status = CCCrypt(
            CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), 0, bytes, bytes.count, Self.iv,
            Array(input), input.count, &output, output.count, &written)
        precondition(status == kCCSuccess && written == input.count)
        return Data(output)
    }
}

/// The Keychain items that hold those secrets.
public enum LoginSecret {
    /// The prebuilt engine looks for this name.
    public static let service = "Cra Safe Storage"
    public static let account = "Chromium"

    /// Voussoir's own secret, made on first use. The app that makes the item may read it without asking.
    public static func own() throws -> String {
        if let secret = try read(service: service, account: account) { return secret }
        let secret = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
        let status = SecItemAdd([
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
            kSecValueData: Data(secret.utf8),
        ] as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return secret
    }

    /// macOS asks the user first, and this waits for the answer.
    public static func arc() throws -> String {
        guard let secret = try read(service: "Arc Safe Storage", account: "Arc") else { throw KeychainError(status: errSecItemNotFound) }
        return secret
    }

    private static func read(service: String, account: String) throws -> String? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecReturnData: true,
        ] as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }
}

public struct KeychainError: LocalizedError {
    public let status: OSStatus
    public var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)" }
}

/// One of Chromium's databases, while no Chromium has it open.
enum LoginDatabase {
    struct Failure: LocalizedError {
        let file: String
        let message: String
        var errorDescription: String? { "\(file): \(message)" }
    }

    struct Count: Equatable {
        var changed = 0
        /// Values the old key does not open. They stay as they are.
        var unreadable = 0
    }

    private final class Recoder {
        let old, new: LoginKey
        var count = Count()
        init(old: LoginKey, new: LoginKey) { (self.old, self.new) = (old, new) }
    }

    /// Encrypts every value in the file with another key, all of them or none, and leaves nothing in SQLite's files beside it.
    static func recode(_ file: URL, from old: LoginKey, to new: LoginKey) throws -> Count {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        func failure() -> Failure { Failure(file: file.lastPathComponent, message: String(cString: sqlite3_errmsg(db))) }
        func run(_ sql: String) throws { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() } }
        func names(_ sql: String) throws -> [String] {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
            var names: [String] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: names.append(String(cString: sqlite3_column_text(statement, 0)))
                case SQLITE_DONE: return names
                default: throw failure()
                }
            }
        }

        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw failure() }
        let recoder = Recoder(old: old, new: new)
        sqlite3_create_function_v2(db, "recode", 1, SQLITE_UTF8, Unmanaged.passUnretained(recoder).toOpaque(), { context, _, values in
            let recoder = Unmanaged<Recoder>.fromOpaque(sqlite3_user_data(context)).takeUnretainedValue()
            let value = values![0]!
            let blob = Data(bytes: sqlite3_value_blob(value), count: Int(sqlite3_value_bytes(value)))
            guard let plain = recoder.old.decrypt(blob) else {
                recoder.count.unreadable += 1
                return sqlite3_result_value(context, value)
            }
            recoder.count.changed += 1
            let recoded = Array(recoder.new.encrypt(plain))
            sqlite3_result_blob(context, recoded, Int32(recoded.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }, nil, nil, nil)

        try run("PRAGMA journal_mode = DELETE")
        try run("BEGIN IMMEDIATE")
        for table in try names("SELECT name FROM pragma_table_list WHERE schema = 'main' AND type = 'table' AND name NOT LIKE 'sqlite_%'") {
            for column in try names("SELECT name FROM pragma_table_info('\(table)')") {
                try run("UPDATE \"\(table)\" SET \"\(column)\" = recode(\"\(column)\") WHERE typeof(\"\(column)\") = 'blob' AND substr(\"\(column)\", 1, 3) = x'763130'")
            }
        }
        try run("COMMIT")
        return recoder.count
    }
}
