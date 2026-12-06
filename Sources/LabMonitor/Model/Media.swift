import Foundation

/// Where media goes on the Pi: ~/media/<library>, which Jellyfin sees as /media/<library>.
enum MediaLibrary: String, CaseIterable, Identifiable {
    case movies = "Movies", shows = "Shows", music = "Music"
    var id: String { rawValue }
    /// The same folder as Jellyfin and Transmission see it inside their containers.
    var containerPath: String { "/media/\(rawValue)" }
}

/// The commands and requests behind Add Media. Pure, so they can be tested.
enum MediaTransfer {
    /// Runs on the Pi with a tar stream on stdin. It unpacks into a hidden staging folder
    /// (Jellyfin skips hidden folders), then hard-links everything into the library without
    /// replacing files that are already there. A cancelled or failed upload leaves nothing behind.
    /// (The staging folder takes the library folder's permissions, since `cp -a` copies them across.)
    static func uploadCommand(_ library: MediaLibrary) -> String {
        """
        set -e
        dest="$HOME/media/\(library.rawValue)"
        mkdir -p "$dest"
        stage=$(mktemp -d "$HOME/media/.upload-XXXXXX")
        trap 'rm -rf "$stage"' EXIT HUP INT TERM
        chmod --reference="$dest" "$stage"
        tar -x -C "$stage"
        cp -al --update=none "$stage"/. "$dest"/
        """
    }

    /// `tar` arguments for this Mac: each item is added by its own name (so folders keep their
    /// name), without macOS metadata files.
    static func tarArguments(_ items: [URL]) -> [String] {
        ["--no-mac-metadata", "--no-xattrs", "--exclude", ".DS_Store", "-cf", "-"]
            + items.flatMap { ["-C", $0.deletingLastPathComponent().path, $0.lastPathComponent] }
    }

    /// Total size of the regular files under `items`, for the progress bar.
    static func totalSize(_ items: [URL]) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        var total: Int64 = 0
        for item in items {
            if let v = try? item.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                total += Int64(v.fileSize ?? 0)
                continue
            }
            let files = FileManager.default.enumerator(at: item, includingPropertiesForKeys: keys)
            while let f = files?.nextObject() as? URL {
                if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                    total += Int64(v.fileSize ?? 0)
                }
            }
        }
        return total
    }

    // MARK: Torrents (Transmission's RPC, called on the Pi)

    /// Calls Transmission on the Pi with the request on stdin. Transmission wants a session id
    /// first (its CSRF guard), and keeps downloads in progress out of the library folders.
    static func torrentCommand(rpcPort: Int) -> String {
        let session = #"{"method":"session-set","arguments":{"incomplete-dir":"/downloads/incomplete","incomplete-dir-enabled":true}}"#
        return """
        set -e
        url=http://127.0.0.1:\(rpcPort)/transmission/rpc
        sid=$(curl -s -o /dev/null -D - "$url" | tr -d '\\r' | sed -n 's/^[Xx]-[Tt]ransmission-[Ss]ession-[Ii]d: //p')
        [ -n "$sid" ] || { echo "Transmission isn't answering on port \(rpcPort)." >&2; exit 1; }
        curl -sf -H "X-Transmission-Session-Id: $sid" -d '\(session)' "$url" >/dev/null
        curl -sf -H "X-Transmission-Session-Id: $sid" --data-binary @- "$url"
        """
    }

    enum TorrentSource {
        case magnet(String)
        case file(Data)
    }

    static func torrentRequest(_ source: TorrentSource, library: MediaLibrary) -> Data {
        var args: [String: String] = ["download-dir": library.containerPath]
        switch source {
        case .magnet(let link): args["filename"] = link
        case .file(let data): args["metainfo"] = data.base64EncodedString()
        }
        let body: [String: Any] = ["method": "torrent-add", "arguments": args]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    /// The torrent's name, or why Transmission refused it.
    static func torrentResult(_ data: Data) -> Result<String, TorrentError> {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.message("Transmission sent an answer Lab Monitor didn't understand."))
        }
        guard json["result"] as? String == "success" else {
            return .failure(.message("Transmission says: \(json["result"] as? String ?? "unknown error")"))
        }
        let args = json["arguments"] as? [String: Any]
        if let added = args?["torrent-added"] as? [String: Any] { return .success(added["name"] as? String ?? "Torrent") }
        if let dup = args?["torrent-duplicate"] as? [String: Any] {
            return .failure(.message("\(dup["name"] as? String ?? "That torrent") is already in Transmission."))
        }
        return .success("Torrent")
    }

    enum TorrentError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    static func isMagnet(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("magnet:?")
    }
}
