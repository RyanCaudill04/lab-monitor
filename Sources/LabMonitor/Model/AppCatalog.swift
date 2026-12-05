import Foundation

/// An app Lab Monitor can install on the Pi: one Docker Compose file, written to
/// ~/lab-apps/<id>/compose.yaml. Its web port is bound to 127.0.0.1 only, so it is
/// reachable just through Lab Monitor's SSH tunnel, never from the network.
struct CatalogApp: Identifiable {
    let id: String
    let name: String
    let summary: String
    let symbol: String
    /// Port on the Pi's 127.0.0.1 serving the web interface.
    let webPort: Int
    let memory: String
    /// Extra folders to create before the first start (outside the app folder).
    let extraFolders: [String]
    /// Shown once after installing: what to do first.
    let firstRun: String
    let compose: String

    var folder: String { "$HOME/lab-apps/\(id)" }
}

enum AppCatalog {
    static let all: [CatalogApp] = [vaultwarden, jellyfin]

    static func app(_ id: String?) -> CatalogApp? { all.first { $0.id == id } }

    static let vaultwarden = CatalogApp(
        id: "vaultwarden",
        name: "Vaultwarden",
        summary: "Password manager that works with the Bitwarden apps and browser extensions.",
        symbol: "lock.shield.fill",
        webPort: 8222,
        memory: "about 50 MB",
        extraFolders: [],
        firstRun: "Create your account, then turn off new sign-ups: set SIGNUPS_ALLOWED to \"false\" in ~/lab-apps/vaultwarden/compose.yaml and choose Update.",
        compose: """
        # Installed by Lab Monitor. Edit freely; Lab Monitor only runs `docker compose` here.
        services:
          vaultwarden:
            image: vaultwarden/server:latest
            container_name: vaultwarden
            restart: unless-stopped
            environment:
              DOMAIN: "http://localhost:8222"
              SIGNUPS_ALLOWED: "true"      # set to "false" once your account exists
            volumes:
              - ./data:/data
            ports:
              - "127.0.0.1:8222:80"        # only reachable through Lab Monitor's SSH tunnel
            labels:
              dev.labmonitor.app: vaultwarden
              dev.labmonitor.web: "8222"
        """)

    static let jellyfin = CatalogApp(
        id: "jellyfin",
        name: "Jellyfin",
        summary: "Media server for your films, shows and music.",
        symbol: "play.tv.fill",
        webPort: 8096,
        memory: "about 200 MB, more while transcoding",
        extraFolders: ["$HOME/media"],
        firstRun: "Put your media in ~/media on the Pi, then add it as a library (it appears as /media inside Jellyfin).",
        compose: """
        # Installed by Lab Monitor. Edit freely; Lab Monitor only runs `docker compose` here.
        services:
          jellyfin:
            image: jellyfin/jellyfin:latest
            container_name: jellyfin
            restart: unless-stopped
            volumes:
              - ./config:/config
              - ./cache:/cache
              - ${HOME}/media:/media:ro    # your films, shows and music
            ports:
              - "127.0.0.1:8096:8096"      # only reachable through Lab Monitor's SSH tunnel
            labels:
              dev.labmonitor.app: jellyfin
              dev.labmonitor.web: "8096"
        """)
}
