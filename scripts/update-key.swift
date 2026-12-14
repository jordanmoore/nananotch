#!/usr/bin/env swift
import CryptoKit
import Foundation
import Security

// The key releases are signed with. The app carries its public half and
// takes a release as an update only if the release's zip is signed with the
// private half, which stays in the login keychain of whoever makes releases.
//
//   swift scripts/update-key.swift generate   makes the key, once, and prints its public half
//   swift scripts/update-key.swift public     prints the public half
//   swift scripts/update-key.swift sign FILE  prints FILE's signature
//   swift scripts/update-key.swift verify FILE SIGNATURE-FILE PUBLIC-HALF
//
// The private half is a password in the keychain named "Nananotch update
// signing key". Nothing here prints it. Keychain Access shows it, to copy
// somewhere safe: without it, copies already installed can't be given an
// update they'll accept.

let service = "uk.co.jordanm.Nananotch.update-key"
let account = "ed25519"
let label = "Nananotch update signing key"

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

enum Kept {
    case key(Curve25519.Signing.PrivateKey)
    case nothing
    /// There's something there that can't be read, or isn't a key.
    case unreadable(String)
}

func kept() -> Kept {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return .nothing }
    guard status == errSecSuccess else {
        return .unreadable(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")
    }
    guard let data = item as? Data, let text = String(data: data, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
        return .unreadable("what's kept there isn't a key")
    }
    return .key(key)
}

func publicHalf(of key: Curve25519.Signing.PrivateKey) -> String {
    key.publicKey.rawRepresentation.base64EncodedString()
}

func keyOrStop() -> Curve25519.Signing.PrivateKey {
    switch kept() {
    case .key(let key): return key
    case .nothing: stop("There's no update key in the keychain. `generate` makes one.")
    case .unreadable(let why): stop("The update key couldn't be read from the keychain: \(why).")
    }
}

func contents(of path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: path) else { stop("Couldn't read \(path).") }
    return data
}

let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case "generate":
    switch kept() {
    case .key(let key):
        FileHandle.standardError.write(Data("There's already a key, and it has been left alone. Its public half:\n".utf8))
        print(publicHalf(of: key))
    case .unreadable(let why):
        stop("Something is kept under the key's name but couldn't be read: \(why). Nothing was made.")
    case .nothing:
        let key = Curve25519.Signing.PrivateKey()
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: label,
            kSecAttrComment as String: "Signs Nananotch's releases, so that copies already installed take them as updates. Keep it, and keep it to yourself.",
            kSecValueData as String: Data(key.rawRepresentation.base64EncodedString().utf8),
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            stop("The key couldn't be kept in the keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"). Nothing was made.")
        }
        // Read back, so that the half printed belongs to the key that was kept.
        guard case .key(let saved) = kept(), publicHalf(of: saved) == publicHalf(of: key) else {
            stop("The key was kept but couldn't be read back.")
        }
        FileHandle.standardError.write(Data("Made \"\(label)\" in the login keychain. Its public half:\n".utf8))
        print(publicHalf(of: key))
    }

case "public":
    print(publicHalf(of: keyOrStop()))

case "sign":
    guard arguments.count == 2 else { stop("sign FILE") }
    guard let signature = try? keyOrStop().signature(for: contents(of: arguments[1])) else { stop("Couldn't sign \(arguments[1]).") }
    print(signature.base64EncodedString())

case "verify":
    guard arguments.count == 4 else { stop("verify FILE SIGNATURE-FILE PUBLIC-HALF") }
    guard let raw = Data(base64Encoded: arguments[3]), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
        stop("\(arguments[3]) isn't the public half of a key.")
    }
    let text = String(data: contents(of: arguments[2]), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard let signature = Data(base64Encoded: text), key.isValidSignature(signature, for: contents(of: arguments[1])) else {
        stop("\(arguments[1]) is not signed by that key.")
    }

default:
    stop("update-key.swift generate | public | sign FILE | verify FILE SIGNATURE-FILE PUBLIC-HALF")
}
