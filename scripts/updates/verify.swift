// Verify the generated enclosure against the public key pinned in this edition.
// Sparkle's sign_update separately verifies the signed XML before this runs.
import CryptoKit
import Foundation

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("Invalid Sparkle update: \(reason)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 4 else { fail("expected appcast, archive and URL") }
let env = ProcessInfo.processInfo.environment
let document = try XMLDocument(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]), options: .nodeLoadExternalEntitiesNever)
let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]), options: .mappedIfSafe)
func field(_ path: String) -> String {
    guard let nodes = try? document.nodes(forXPath: "/rss/channel/" + path),
          nodes.count == 1, let value = nodes[0].stringValue else { fail(path) }
    return value
}
guard field("sparkle:bundleIdentifier") == "de.shyim.BudRelay",
      field("item/sparkle:shortVersionString") == env["BUDRELAY_VERSION"],
      field("item/sparkle:version") == env["BUDRELAY_BUILD_NUMBER"],
      field("item/sparkle:minimumSystemVersion") == "15.4",
      field("item/sparkle:hardwareRequirements") == "arm64",
      field("item/enclosure/@url") == CommandLine.arguments[3],
      field("item/enclosure/@length") == String(archive.count) else { fail("feed metadata") }
guard let publicData = Data(base64Encoded: env["BUDRELAY_UPDATE_KEY"] ?? ""),
      let signature = Data(base64Encoded: field("item/enclosure/@sparkle:edSignature")),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicData),
      key.isValidSignature(signature, for: archive) else { fail("archive signature or edition key") }
print("Verified \(CommandLine.arguments[3])")
