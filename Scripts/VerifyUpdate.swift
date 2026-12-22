import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 7, let publicKey = Data(base64Encoded: arguments[1]),
      let signature = Data(base64Encoded: arguments[3]), let length = Int(arguments[5]),
      let feedSignature = Data(base64Encoded: arguments[6]) else { exit(2) }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[2]), options: .mappedIfSafe)
let feed = try Data(contentsOf: URL(fileURLWithPath: arguments[4]))
guard key.isValidSignature(signature, for: archive),
      key.isValidSignature(feedSignature, for: feed.prefix(length)) else {
    FileHandle.standardError.write(Data("Update or feed signature doesn't match the app's public key.\n".utf8))
    exit(1)
}
