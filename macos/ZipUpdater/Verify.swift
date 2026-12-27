// Run on the build host only. Catch key mismatches before publishing a ZIP.
import CryptoKit
import Foundation

let input = CommandLine.arguments
guard let info = NSDictionary(contentsOfFile: input[1]),
      let encoded = info["SUPublicEDKey"] as? String,
      let key = Data(base64Encoded: encoded),
      let signature = Data(base64Encoded: input[3]) else {
    exit(1)
}
let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: key)
let archive = try Data(contentsOf: URL(fileURLWithPath: input[2]), options: .mappedIfSafe)
guard verifier.isValidSignature(signature, for: archive) else {
    print("Sparkle signing key does not match the app's update key")
    exit(1)
}
