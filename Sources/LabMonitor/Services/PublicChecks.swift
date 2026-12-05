import Foundation

/// Result of hitting one of your public hostnames from the Mac,
/// i.e. through Cloudflare's edge and down the tunnel, like a real visitor.
struct PublicCheck: Identifiable {
    let url: String
    let status: Int?
    let latencyMs: Double?
    let cfRay: String?          // which Cloudflare data center answered
    let error: String?
    let checkedAt: Date
    var id: String { url }
    /// Cloudflare Access login pages (302/401/403) still prove the tunnel is up.
    var isUp: Bool { (status ?? 999) < 500 }
    /// 530 / 1033 / 502 from Cloudflare usually mean "tunnel not connected".
    var tunnelProblem: Bool { [502, 530].contains(status ?? 0) }
}

enum PublicChecker {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: c)
    }()

    static func check(_ urls: [String]) async -> [PublicCheck] {
        await withTaskGroup(of: PublicCheck.self) { group in
            for url in urls { group.addTask { await checkOne(url) } }
            var out: [PublicCheck] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.url < $1.url }
        }
    }

    private static func checkOne(_ urlString: String) async -> PublicCheck {
        guard let url = URL(string: urlString) else {
            return PublicCheck(url: urlString, status: nil, latencyMs: nil, cfRay: nil, error: "Bad URL", checkedAt: Date())
        }
        var req = URLRequest(url: url)
        req.setValue("LabMonitor/1.0 (uptime check)", forHTTPHeaderField: "User-Agent")
        let start = Date()
        do {
            let (_, resp) = try await session.data(for: req)
            let http = resp as? HTTPURLResponse
            return PublicCheck(url: urlString, status: http?.statusCode,
                               latencyMs: Date().timeIntervalSince(start) * 1000,
                               cfRay: http?.value(forHTTPHeaderField: "cf-ray"),
                               error: nil, checkedAt: Date())
        } catch {
            return PublicCheck(url: urlString, status: nil, latencyMs: nil, cfRay: nil,
                               error: error.localizedDescription, checkedAt: Date())
        }
    }
}
