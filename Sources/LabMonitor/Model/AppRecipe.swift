import Foundation

/// How to install an app on the Pi: where to download it from, and the commands that set it
/// up and manage it. `installer.py` downloads the URL into ~/lab-apps/<id>, saves the commands
/// as .lab/<command>.sh there, and runs setup. Every command runs with `sh` in that folder.
struct AppRecipe: Identifiable, Encodable {
    var id = ""
    var name = ""
    var summary = ""
    var symbol = "shippingbox.fill"
    /// Optional. A git repository is cloned, a .tar/.zip archive unpacked, any other file saved as is.
    var url = ""
    /// Port on the Pi's 127.0.0.1 serving the web interface, if there is one.
    var webPort: Int?
    var setup = ""
    var update = ""
    var uninstall = ""
    /// Only needed for apps that aren't containers: containers are started and stopped directly.
    var start = ""
    var stop = ""

    // Shown for presets only; not sent to the Pi.
    var memory: String?
    var firstRun: String?

    enum CodingKeys: String, CodingKey {
        case id, name, summary, symbol, url, webPort = "web_port", setup, update, uninstall, start, stop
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

/// Ready-made recipes. Installing one opens the same form as a custom app, filled in.
enum AppPresets {
    static let all: [AppRecipe] = [vaultwarden, jellyfin]

    /// Docker Compose apps share the same management commands.
    private static func compose(_ yaml: String) -> String {
        "cat > compose.yaml <<'EOF'\n\(yaml)\nEOF\ndocker compose up -d --quiet-pull"
    }
    private static let composeUpdate = "docker compose pull --quiet\ndocker compose up -d"
    private static let composeDown = "docker compose down"

    static let vaultwarden = AppRecipe(
        id: "vaultwarden",
        name: "Vaultwarden",
        summary: "Password manager that works with the Bitwarden apps and browser extensions.",
        symbol: "lock.shield.fill",
        webPort: 8222,
        setup: compose("""
        services:
          vaultwarden:
            image: vaultwarden/server:latest
            container_name: vaultwarden
            restart: unless-stopped
            environment:
              DOMAIN: "http://localhost:8222"
              SIGNUPS_ALLOWED: "true"  # "false" once you have an account
            volumes:
              - ./data:/data
            ports:
              - "127.0.0.1:8222:80"  # loopback: open it through Lab Monitor
        """),
        update: composeUpdate,
        uninstall: composeDown,
        memory: "about 50 MB",
        firstRun: "Create your account, then turn off new sign-ups: set SIGNUPS_ALLOWED to \"false\" in ~/lab-apps/vaultwarden/compose.yaml and choose Update.")

    static let jellyfin = AppRecipe(
        id: "jellyfin",
        name: "Jellyfin",
        summary: "Media server for your films, shows and music.",
        symbol: "play.tv.fill",
        webPort: 8096,
        setup: "mkdir -p \"$HOME/media\"\n" + compose("""
        services:
          jellyfin:
            image: jellyfin/jellyfin:latest
            container_name: jellyfin
            restart: unless-stopped
            volumes:
              - ./config:/config
              - ./cache:/cache
              - ${HOME}/media:/media:ro  # films, shows, music
            ports:
              - "127.0.0.1:8096:8096"  # loopback: open it through Lab Monitor
        """),
        update: composeUpdate,
        uninstall: composeDown,
        memory: "about 200 MB, more while transcoding",
        firstRun: "Put your media in ~/media on the Pi, then add it as a library (it appears as /media inside Jellyfin).")
}
