import Foundation

enum LanInvitation {
    static func containsCredentials(_ value: String) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("BC1-") { return true }
        guard text.count <= 1024 else { return false }
        var encoded = text.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["Version"] as? Int == 1,
              object["Address"] is String,
              let pin = object["Pin"] as? String, pin.count == 64,
              let token = object["Token"] as? String, token.count == 43 else { return false }
        return true
    }
}
