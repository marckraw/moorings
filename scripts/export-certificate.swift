// Writes one signing certificate with its key from your keychain to a .p12 file.
//   swift scripts/export-certificate.swift <team> <file> < the password for the file
// Only this one, unlike `security export`, which takes every key there is. macOS asks you before
// it lets the key out.
import Foundation
import Security

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("   \(message)\n".utf8))
  exit(1)
}
func words(_ status: OSStatus) -> String {
  SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
}

guard CommandLine.arguments.count == 3, let password = readLine(), !password.isEmpty else {
  fail("usage: export-certificate.swift <team> <file> < password")
}
let (team, file) = (CommandLine.arguments[1], CommandLine.arguments[2])

let query: [CFString: Any] = [
  kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true,
]
var found: CFTypeRef?
let status = SecItemCopyMatching(query as CFDictionary, &found)
guard status == errSecSuccess, let identities = found as? [SecIdentity] else {
  fail("The keychain has no signing certificate: \(words(status))")
}

/// Of several, the one that is good for longest.
let wanted = identities.compactMap {
  identity -> (identity: SecIdentity, name: String, end: Date)? in
  var certificate: SecCertificate?
  SecIdentityCopyCertificate(identity, &certificate)
  guard let certificate, let name = SecCertificateCopySubjectSummary(certificate) as String?,
    name.hasPrefix("Developer ID Application:"), name.hasSuffix("(\(team))"),
    let end = SecCertificateCopyNotValidAfterDate(certificate) as Date?, end > .now
  else { return nil }
  return (identity, name, end)
}.max { $0.end < $1.end }
guard let wanted else {
  fail("There is no valid Developer ID Application certificate of team \(team).")
}

let secret = password as CFString
var how = SecItemImportExportKeyParameters()
how.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
how.passphrase = Unmanaged.passUnretained(secret)
var data: CFData?
let exported = withExtendedLifetime(secret) {
  SecItemExport(wanted.identity, .formatPKCS12, [], &how, &data)
}
guard exported == errSecSuccess, let data = data as Data? else {
  fail("The keychain kept it: \(words(exported))")
}
guard
  FileManager.default.createFile(
    atPath: file, contents: data, attributes: [.posixPermissions: 0o600])
else { fail("Can't write \(file)") }
print("   \(wanted.name), good until \(wanted.end.formatted(date: .abbreviated, time: .omitted))")
