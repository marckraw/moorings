import Foundation
import Security

/// This Mac's own certificate authority for names under .localhost. The router makes it and
/// signs with it; here macOS is asked to trust it, for your user only.
public enum Authority {
  private static let file = Paths.folder.appending(path: "authority.pem")

  /// Makes it when there is none, and asks for trust when it isn't given yet. macOS then asks for
  /// your password: no program can do this on its own.
  static func prepare(with router: URL) throws {
    try Shell.run(router.path, "authority", Paths.folder.path)
    guard !isTrusted else { return }
    guard let certificate else { throw RouterError.noAuthority }
    // Browsers get the certificate from the keychain, and the trust from its settings.
    let item: [CFString: Any] = [kSecClass: kSecClassCertificate, kSecValueRef: certificate]
    let added = SecItemAdd(item as CFDictionary, nil)
    guard added == errSecSuccess || added == errSecDuplicateItem else {
      throw RouterError.notTrusted(added)
    }
    // For the identity of websites, and for nothing else a certificate can be used for.
    let settings: [String: Any] = [
      kSecTrustSettingsPolicy: SecPolicyCreateSSL(true, nil),
      kSecTrustSettingsResult: NSNumber(value: SecTrustSettingsResult.trustRoot.rawValue),
    ]
    let trusted = SecTrustSettingsSetTrustSettings(certificate, .user, [settings] as CFArray)
    guard trusted == errSecSuccess else { throw RouterError.notTrusted(trusted) }
  }

  /// By you, or by whoever looks after this Mac.
  public static var isTrusted: Bool { isTrusted(in: .user) || isTrusted(in: .admin) }

  private static func isTrusted(in domain: SecTrustSettingsDomain) -> Bool {
    guard let certificate else { return false }
    var settings: CFArray?
    return SecTrustSettingsCopyTrustSettings(certificate, domain, &settings) == errSecSuccess
  }

  /// Takes the trust back and removes the authority. macOS asks for this too.
  static func remove() throws {
    if let certificate {
      if isTrusted(in: .user) {
        let removed = SecTrustSettingsRemoveTrustSettings(certificate, .user)
        guard removed == errSecSuccess else { throw RouterError.notTrusted(removed) }
      }
      SecItemDelete(
        [kSecClass: kSecClassCertificate, kSecMatchItemList: [certificate]] as CFDictionary)
    }
    for name in ["authority.pem", "issuer.pem", "issuer-key.pem"] {
      try? FileManager.default.removeItem(at: Paths.folder.appending(path: name))
    }
  }

  private static var certificate: SecCertificate? {
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    let lines = text.split(separator: "\n").filter { !$0.hasPrefix("-----") }
    return Data(base64Encoded: lines.joined())
      .flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }
  }
}
