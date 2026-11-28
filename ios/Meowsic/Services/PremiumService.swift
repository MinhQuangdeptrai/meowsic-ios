import CryptoKit
import Foundation

struct PremiumValidationResult {
    let valid: Bool
    let type: String // "redeem_code" | "license_key" | "dev_code"
    let isDevCode: Bool
    let reusable: Bool
    let reason: String
    let masked: String
    let expiresAt: Int64
    let keyId: String
    let tier: String
    let claimId: String
}

enum PremiumService {
    private static let codeSalt = "meowsic-pre-v1:"
    private static let keyPrefix = "MEOWKEY"
    private static let keySignDomain = "meowsic-key-v1:"
    /// Raw 32-byte Ed25519 public key matching DEFAULT_PUBLIC_KEY_PEM in pc/lib/premium.js
    private static let publicKeyRawB64 = "KLjmF0vZ6k5vRvEh6hNPzSRS7wAdXxid/cFwzIphui4="

    private static let revokedKeyIds: Set<String> = []

    /// SHA-256 digests of the 30 official Meowsic PRE activation codes (salted)
    private static let validCodeHashes: Set<String> = [
        "4bc4c6716663b0bf1472fd008cfbf053827e95dfcd145cc029e08c08b17554ec",
        "8886647dd7adc0aea1834cc6bcbe490eff377563e300e85618197bce1a7ceb25",
        "a9a84f9c88a4c1d7ed173d12c0fa77fad89a80d58f1930fd5bb7777c9fcfeb1e",
        "9c5e57c997100d3a6c683c346606a25185ff6f45bc95cc9a21c7067a1552eda0",
        "9be8170d6e00e6e2865ce4c0929cec6a82bcad01d06fe5ecaa77accac2614b53",
        "3e5972bef25fcb9a5d96f671805252f1276175a4bfe56c962d2314e884fd222f",
        "a92e33b3b828afaac795a29e118b900aa7e54861700311f22c38b41af9feabc8",
        "730d3d8bca509bd2dde0c49164cb82aceca446cc5d4eca8cf305ae9f257e8f08",
        "68602fb9992b280b16b70d15c11b9d007c8aa1f2c993083c19997adea12dc454",
        "8c341cd48670cc96eef7605b18a4e311a844c919c5c28893e7bce5ff9cca6314",
        "d9ec461d4cc8a69bca7587f72852f6acb58834a20077324ccd6b8f0bdffa5714",
        "8737f2d516841ac5b47ea6d0621106d315a79ee6df86b750fce04f4328307f52",
        "a56f2f4cea0ce66f26e7aa6cf0584bd4c0cb607619c3c3b309ae0d0b963e29dc",
        "4c85c310225e124a43346e585450d81e087ee582d7b2fbd2fe37ea78f50b6bee",
        "921930c3f0df903c79981bd038b5e80a2d0760a53f2672e3baf8570e75a1b000",
        "4d1b3000b2c5d06c2551502f58bfcccc7b469a3cfcc547fd5f769f632efa9265",
        "0b822d3a0959057578357f0e0a54e13108341029943d89bbfb739279cebc9750",
        "fc9687416209ffb74c66de4c590f50ccba222d03c7dc00783bb4643a29823719",
        "02a3f0e18578019dd55efb28d49f26738d0b245a9f8c3ffba38068524573c761",
        "ab2b9f2335a88f0e7f8493151951035f8029926b11c97baf88218ccb60c647b6",
        "3d66985d23ad4405ecaaa72fa3adca3d304fd1326d314bf9fd813dc978ba8a08",
        "d546f198963c9dfd63eda59619d8f3185b2235767f0b2692169399482b7c9423",
        "2bcd2084cf9120efeb8f6dc623413a40bc9b904068f35cb165aece11af1de5b3",
        "789e70d16dcb1e5784c5335b5f156e8364f9d5d6e86dde985260fa19601f12b5",
        "c21dd54959068c8649f660d30bcf74345f55799f74863a9153cbf19f2425cf6f",
        "62ec7c9b053bd852e496e15a8e85686cdcc3f2ed96846ee7863c0e4f4ff7e0dc",
        "5e52675c96cdb8abc731d54468b0befb305365aecb00fdecd78f48965c52e69c",
        "aab382ad8a7373e777fcd10946d41a4bebefcca41e691afd605b30318943e1fa",
        "17a612c962be9ff98b700b810a35ddf1ed78255d20ddbf0ab3db3557af20f944",
        "77dd8b86f4a3a7561e330c615b31dda0e81b8408dddea0ff55687518a8617ac3"
    ]

    private static let devCodeHashes: Set<String> = [
        "05e4ddb76c2aae35a5dca4511b4dceef1a9813c14f5ce6d0c66e5579276eb2d2"
    ]

    static func isPremiumActive(_ settings: AppSettings, nowMs: Int64 = TimeFormatters.nowMs()) -> Bool {
        if settings.devModeUnlocked { return true }
        guard settings.premiumUnlocked else { return false }
        let kid = settings.premiumKeyId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !kid.isEmpty && revokedKeyIds.contains(kid) { return false }
        if settings.premiumExpiresAt > 0 && nowMs > settings.premiumExpiresAt { return false }
        return true
    }

    static func normalizeRedeemCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let alnum = trimmed.replacingOccurrences(of: "[^A-Z0-9]", with: "", options: .regularExpression)
        if alnum.count == 15 && (alnum.hasPrefix("MEOWPRE") || alnum.hasPrefix("MEOWDEV")) {
            let p1 = alnum.prefix(4)
            let p2 = alnum.dropFirst(4).prefix(3)
            let p3 = alnum.dropFirst(7).prefix(4)
            let p4 = alnum.dropFirst(11).prefix(4)
            return "\(p1)-\(p2)-\(p3)-\(p4)"
        }
        return trimmed
    }

    static func hashRedeemCode(_ raw: String) -> String {
        let normalized = normalizeRedeemCode(raw)
        let digest = SHA256.hash(data: Data("\(codeSalt)\(normalized)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func maskRedeemCode(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("\(keyPrefix).") {
            let tail = s.components(separatedBy: ".").dropFirst().first?.suffix(6) ?? "KEY"
            return "MEOWKEY-****-\(tail.uppercased())"
        }
        let norm = normalizeRedeemCode(raw)
        let parts = norm.components(separatedBy: "-")
        if parts.count == 4 && parts[3].count >= 4 {
            return "MEOW-PRE-****-\(parts[3].suffix(4))"
        }
        return "MEOW-PRE-****"
    }

    static func validateActivationInput(_ raw: String, nowMs: Int64 = TimeFormatters.nowMs()) -> PremiumValidationResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\(keyPrefix).") {
            return validateLicenseKey(trimmed, nowMs: nowMs)
        }
        return validateRedeemCode(trimmed)
    }

    private static func validateRedeemCode(_ raw: String) -> PremiumValidationResult {
        let norm = normalizeRedeemCode(raw)
        let hash = hashRedeemCode(norm)
        if !norm.isEmpty && devCodeHashes.contains(hash) {
            let tail = String(norm.suffix(4))
            return PremiumValidationResult(
                valid: true,
                type: "dev_code",
                isDevCode: true,
                reusable: true,
                reason: "OK",
                masked: "MEOW-DEV-****-\(tail)",
                expiresAt: 0,
                keyId: "DEV-ROOT",
                tier: "DEV",
                claimId: "dev_\(hash)"
            )
        }
        let valid = !norm.isEmpty && validCodeHashes.contains(hash)
        return PremiumValidationResult(
            valid: valid,
            type: "redeem_code",
            isDevCode: false,
            reusable: false,
            reason: valid ? "OK" : "INVALID",
            masked: valid ? maskRedeemCode(norm) : "",
            expiresAt: 0,
            keyId: "",
            tier: valid ? "PRE" : "",
            claimId: valid ? "code_\(hash)" : ""
        )
    }

    private static func validateLicenseKey(_ token: String, nowMs: Int64) -> PremiumValidationResult {
        func fail(_ reason: String, keyId: String = "", exp: Int64 = 0) -> PremiumValidationResult {
            PremiumValidationResult(
                valid: false,
                type: "license_key",
                isDevCode: false,
                reusable: false,
                reason: reason,
                masked: "",
                expiresAt: exp,
                keyId: keyId,
                tier: "",
                claimId: ""
            )
        }

        let parts = token.components(separatedBy: ".")
        guard parts.count == 3, parts[0] == keyPrefix, !parts[1].isEmpty, !parts[2].isEmpty else {
            return fail("INVALID_FORMAT")
        }
        let payloadB64 = parts[1]
        let sigB64 = parts[2]

        guard let pubRaw = Data(base64Encoded: publicKeyRawB64),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubRaw),
              let sigData = decodeBase64Url(sigB64),
              let payloadData = decodeBase64Url(payloadB64) else {
            return fail("INVALID_FORMAT")
        }

        let signedMessage = Data("\(keySignDomain)\(payloadB64)".utf8)
        guard pubKey.isValidSignature(sigData, for: signedMessage) else {
            return fail("INVALID_SIGNATURE")
        }

        guard let payload = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return fail("CORRUPT_PAYLOAD")
        }

        let keyId = (payload["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyId.isEmpty else { return fail("MISSING_KEY_ID") }
        if revokedKeyIds.contains(keyId) { return fail("REVOKED", keyId: keyId) }

        let exp = (payload["exp"] as? NSNumber)?.int64Value ?? 0
        if exp > 0 && nowMs > exp {
            return fail("EXPIRED", keyId: keyId, exp: exp)
        }
        let tier = ((payload["tier"] as? String) ?? "PRE").uppercased()
        return PremiumValidationResult(
            valid: true,
            type: "license_key",
            isDevCode: false,
            reusable: false,
            reason: "OK",
            masked: maskRedeemCode(token),
            expiresAt: max(0, exp),
            keyId: keyId,
            tier: tier,
            claimId: "key_\(keyId)"
        )
    }

    /// Checks & claims a single-use key against Firestore `redeemed_keys/{claimId}` when configured.
    static func checkAndClaimRemote(claimId: String, masked: String, tier: String, deviceId: String, uid: String, config: FirebaseWebConfig?) async -> Bool {
        guard let config, config.isConfigured, !claimId.isEmpty else { return true }
        let base = "https://firestore.googleapis.com/v1/projects/\(config.projectId)/databases/(default)/documents"
        guard let getUrl = URL(string: "\(base)/redeemed_keys/\(claimId)") else { return true }

        if let (_, resp) = try? await URLSession.shared.data(from: getUrl),
           let http = resp as? HTTPURLResponse, http.statusCode == 200 {
            return false // Already claimed
        }

        guard let createUrl = URL(string: "\(base)/redeemed_keys?documentId=\(claimId)") else { return true }
        var req = URLRequest(url: createUrl)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "fields": [
                "claimId": ["stringValue": claimId],
                "codeMasked": ["stringValue": masked],
                "tier": ["stringValue": tier],
                "deviceId": ["stringValue": deviceId],
                "uid": ["stringValue": uid],
                "redeemedAt": ["integerValue": String(TimeFormatters.nowMs())]
            ]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        if let (_, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 409 {
            return false
        }
        return true
    }

    private static func decodeBase64Url(_ str: String) -> Data? {
        var b64 = str.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        return Data(base64Encoded: b64)
    }
}
