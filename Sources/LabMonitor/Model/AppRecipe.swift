import Foundation

/// What `installer.py` receives: where to download the app from, files to write, and the
/// commands that set it up and manage it. It all lands in ~/lab-apps/<id> on the Pi, with the
/// commands saved as .lab/<command>.sh. Every command runs with `sh` in that folder.
struct AppRecipe: Encodable {
    var id = ""
    var name = ""
    var summary = ""
    var symbol = "shippingbox.fill"
    /// Optional. A git repository is cloned, a .tar/.zip archive unpacked, any other file saved as is.
    var url = ""
    /// Port on the Pi's 127.0.0.1 serving the web interface, if there is one.
    var webPort: Int?
    /// Written into the app's folder before setup runs (e.g. a generated compose.yaml).
    var files: [String: String] = [:]
    var setup = ""
    var update = ""
    var uninstall = ""
    var start = ""
    var stop = ""

    enum CodingKeys: String, CodingKey {
        case id, name, summary, symbol, url, webPort = "web_port", files, setup, update, uninstall, start, stop
    }

    /// Folder-safe id from a name: "My App 2" -> "my-app-2". Same rule installer.py checks.
    static func slug(_ name: String) -> String {
        let words = name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return String(words.joined(separator: "-").prefix(40))
    }

    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) != nil
    }
}

/// The install form's contents. Each kind asks for different things, and `recipe()` turns
/// them into the one format the installer understands.
struct AppDraft {
    enum Kind: String, CaseIterable, Identifiable {
        case container, git, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .container: return "Container"
            case .git: return "Git repo"
            case .other: return "Other"
            }
        }
        var blurb: String {
            switch self {
            case .container: return "Run a Docker image, or a compose file you paste in."
            case .git: return "Clone a repository that has its own compose file, then build and run it."
            case .other: return "Download anything and set it up with your own commands."
            }
        }
        var symbol: String {
            switch self {
            case .container: return "shippingbox.fill"
            case .git: return "arrow.triangle.branch"
            case .other: return "terminal.fill"
            }
        }
    }

    var kind: Kind
    var id = ""
    var name = ""
    var summary = ""
    var symbol: String
    /// Port on the Pi, as typed.
    var webPort = ""

    // Container
    var useComposeFile = false
    var image = ""
    /// Port inside the container; empty means the same as `webPort`.
    var containerPort = ""
    /// One per line: `./data:/data`.
    var volumes = ""
    /// One per line: `KEY=value`.
    var environment = ""
    var composeFile = ""

    // Git repo and Other
    var url = ""
    var setup = ""
    var update = ""
    var uninstall = ""
    var start = ""
    var stop = ""

    // Presets only; never sent to the Pi.
    var memory: String?
    var firstRun: String?

    /// A blank form for `kind`, with that kind's usual commands filled in.
    init(kind: Kind) {
        self.kind = kind
        symbol = kind.symbol
        if kind == .git {
            setup = "docker compose up -d --build"
            update = "git pull --ff-only\ndocker compose up -d --build"
            uninstall = "docker compose down"
        }
    }

    /// Why it can't be installed yet, if it can't. `taken` holds the folders already in use.
    func problem(taken: Set<String>) -> String? {
        if name.trimmed.isEmpty { return "Give the app a name." }
        if !AppRecipe.isValidID(id) { return "The folder name can only use lowercase letters, digits and dashes." }
        if taken.contains(id) { return "An app is already installed in ~/lab-apps/\(id)." }
        if !webPort.isEmpty, Self.port(webPort) == nil { return "The web port must be a number from 1 to 65535." }
        switch kind {
        case .container where useComposeFile:
            if composeFile.trimmed.isEmpty { return "Paste the compose file." }
        case .container:
            if image.trimmed.isEmpty { return "Enter the image to run, like louislam/uptime-kuma:1." }
            if !containerPort.isEmpty, Self.port(containerPort) == nil { return "The container port must be a number from 1 to 65535." }
            if !containerPort.isEmpty, webPort.isEmpty { return "Add the web port on the Pi for the container port." }
            if let bad = Self.lines(volumes).first(where: { !$0.contains(":") }) { return "\"\(bad)\" needs the form folder:path, like ./data:/data." }
            if let bad = Self.lines(environment).first(where: { Self.envPair($0) == nil }) { return "\"\(bad)\" needs the form KEY=value." }
        case .git:
            if url.trimmed.isEmpty { return "Enter the repository URL." }
        case .other:
            if url.trimmed.isEmpty && setup.trimmed.isEmpty { return "Add a download URL, setup commands, or both." }
        }
        return nil
    }

    func recipe() -> AppRecipe {
        var r = AppRecipe(id: id, name: name.trimmed, summary: summary, symbol: symbol,
                          url: url.trimmed, webPort: Self.port(webPort),
                          setup: setup, update: update, uninstall: uninstall, start: start, stop: stop)
        guard kind == .container else { return r }
        r.url = ""
        r.files = ["compose.yaml": useComposeFile ? composeFile : generatedCompose()]
        // Make bind-mounted folders first, so they belong to you rather than root.
        let folders = useComposeFile ? [] : Self.lines(volumes).compactMap { Self.ownFolder($0) }
        r.setup = (folders.isEmpty ? "" : "mkdir -p \(folders.joined(separator: " "))\n") + "docker compose up -d --quiet-pull"
        r.update = "docker compose pull --quiet\ndocker compose up -d"
        r.uninstall = "docker compose down"
        r.start = ""
        r.stop = ""
        return r
    }

    /// A compose file for the image fields. The web port is published on 127.0.0.1 only.
    func generatedCompose() -> String {
        var y = "services:\n  \(id):\n    image: \(Self.quoted(image.trimmed))\n    container_name: \(id)\n    restart: unless-stopped\n"
        let env = Self.lines(environment).compactMap(Self.envPair)
        if !env.isEmpty {
            y += "    environment:\n" + env.map { "      \($0.key): \(Self.quoted($0.value))\n" }.joined()
        }
        let vols = Self.lines(volumes)
        if !vols.isEmpty {
            y += "    volumes:\n" + vols.map { "      - \(Self.quoted($0))\n" }.joined()
        }
        if let web = Self.port(webPort) {
            let inside = Self.port(containerPort) ?? web
            y += "    ports:\n      - \"127.0.0.1:\(web):\(inside)\"   # open it through Lab Monitor\n"
        }
        return y
    }

    // MARK: Parsing helpers

    static func port(_ s: String) -> Int? {
        guard let p = Int(s.trimmed), (1...65535).contains(p) else { return nil }
        return p
    }

    static func lines(_ s: String) -> [String] {
        s.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    static func envPair(_ line: String) -> (key: String, value: String)? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let key = String(line[..<eq]).trimmed
        guard key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else { return nil }
        return (key, String(line[line.index(after: eq)...]).trimmed)
    }

    /// The host side of `./data:/data` as a shell word, if it's a folder of yours to create.
    static func ownFolder(_ volume: String) -> String? {
        let host = String(volume.split(separator: ":", maxSplits: 1)[0])
        for prefix in ["${HOME}/", "~/"] where host.hasPrefix(prefix) {
            return "\"$HOME/\"" + shellQuote(String(host.dropFirst(prefix.count)))
        }
        return host.hasPrefix("./") ? shellQuote(host) : nil
    }

    /// A YAML double-quoted string (JSON strings are valid YAML).
    static func quoted(_ s: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = (try? encoder.encode(s)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Ready-made apps. Installing one opens its form, filled in and editable.
enum AppPresets {
    static let all: [AppDraft] = [vaultwarden, jellyfin, transmission]

    static let vaultwarden: AppDraft = {
        var d = AppDraft(kind: .container)
        d.id = "vaultwarden"
        d.name = "Vaultwarden"
        d.summary = "Password manager that works with the Bitwarden apps and browser extensions."
        d.symbol = "lock.shield.fill"
        d.image = "vaultwarden/server:latest"
        d.webPort = "8222"
        d.containerPort = "80"
        d.volumes = "./data:/data"
        d.environment = "DOMAIN=http://localhost:8222\nSIGNUPS_ALLOWED=true"
        d.memory = "about 50 MB"
        d.firstRun = "Create your account, then turn off new sign-ups: set SIGNUPS_ALLOWED to \"false\" in ~/lab-apps/vaultwarden/compose.yaml and choose Update."
        return d
    }()

    static let jellyfin: AppDraft = {
        var d = AppDraft(kind: .container)
        d.id = "jellyfin"
        d.name = "Jellyfin"
        d.summary = "Media server for your films, shows and music."
        d.symbol = "play.tv.fill"
        d.image = "jellyfin/jellyfin:latest"
        d.webPort = "8096"
        d.volumes = "./config:/config\n./cache:/cache\n${HOME}/media:/media:ro"
        d.memory = "about 200 MB, more while transcoding"
        d.firstRun = "Put your media in ~/media on the Pi, then add it as a library (it appears as /media inside Jellyfin)."
        return d
    }()

    /// Torrents added from Add Media download here, then land in ~/media for Jellyfin.
    /// Its peer port isn't published, so it only makes outgoing connections.
    static let transmission: AppDraft = {
        var d = AppDraft(kind: .container)
        d.id = "transmission"
        d.name = "Transmission"
        d.summary = "Torrent client. Add torrents from Jellyfin's Add Media; finished downloads land in your library."
        d.symbol = "arrow.down.circle.fill"
        d.image = "lscr.io/linuxserver/transmission:latest"
        d.webPort = "9091"
        d.volumes = "./config:/config\n./downloads:/downloads\n${HOME}/media:/media"
        d.environment = "PUID=1000\nPGID=1000\nTZ=\(TimeZone.current.identifier)"
        d.memory = "about 30 MB"
        d.firstRun = "Add a torrent from Jellyfin's Add Media (or drop a .torrent file on Jellyfin). Downloads in progress stay in ~/lab-apps/transmission/downloads and move into ~/media when they finish. PUID and PGID 1000 are the Pi's first user; change them in compose.yaml if yours differ."
        return d
    }()
}
