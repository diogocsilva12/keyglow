import Foundation

/// A published version of KeyGlow, as GitHub describes it.
public struct Release: Decodable, Equatable, Sendable {
    public static let page = URL(string: "https://github.com/diogocsilva12/keyglow/releases/latest")!
    static let latest = URL(string: "https://api.github.com/repos/diogocsilva12/keyglow/releases/latest")!

    public let version: String
    let diskImage: URL
    let sha256: String

    init(version: String, diskImage: URL, sha256: String) {
        self.version = version
        self.diskImage = diskImage
        self.sha256 = sha256
    }

    private enum Key: String, CodingKey {
        case tag = "tag_name"
        case assets
    }

    private struct Asset: Decodable {
        let name: String
        let digest: String
        let url: URL

        enum CodingKeys: String, CodingKey {
            case name, digest
            case url = "browser_download_url"
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let tag = try container.decode(String.self, forKey: .tag)
        let assets = try container.decode([Asset].self, forKey: .assets)
        guard let asset = assets.first(where: { $0.name == "KeyGlow.dmg" }), asset.digest.hasPrefix("sha256:") else {
            throw DecodingError.dataCorruptedError(forKey: .assets, in: container,
                                                   debugDescription: "No disk image with a checksum")
        }
        version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        diskImage = asset.url
        sha256 = String(asset.digest.dropFirst("sha256:".count))
    }

    func isNewer(than other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedDescending
    }
}
