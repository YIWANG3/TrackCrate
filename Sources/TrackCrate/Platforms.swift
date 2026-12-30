import Foundation

/// Only platform failures belong here. A missing file, a stopped job, or an ffmpeg
/// error must not stop other downloads.
struct SiteFailure: LocalizedError {
    enum Reason { case limited, verification, login, unavailable, timeout, network, setup, invalid }
    let reason: Reason
    var retryAfter: Double?
    var errorDescription: String? {
        switch reason {
        case .limited: L("请求过于频繁，请稍后再试")
        case .verification: L("平台要求验证，已暂停请求")
        case .login: L("需要登录，访客无法访问")
        case .unavailable: L("视频已删除、不可用或不在公开访问范围内")
        case .timeout: L("请求超时，请稍后再试")
        case .network: L("暂时无法连接，请检查网络")
        case .setup: L("需要安装或更新 bilibili-cli，请查看设置里的工具说明")
        case .invalid: L("平台返回的数据不完整")
        }
    }

    var cooldown: TimeInterval? {
        switch reason {
        case .limited: return max(1, retryAfter ?? 120)
        case .verification: return 300
        case .timeout, .network: return 15
        default: return nil
        }
    }

    static func parse(_ text: String) -> SiteFailure? {
        let value = text.lowercased()
        func has(_ patterns: String...) -> Bool { patterns.contains(where: value.contains) }
        if has("rate_limit", "too many requests", "http error 429", "http 429", "error: 429", "频繁", "限流") {
            let seconds = value.firstMatch(of: /retry-after:\s*([0-9]+)/).flatMap { Double($0.1) }
            return SiteFailure(reason: .limited, retryAfter: seconds)
        }
        if has("captcha", "verification", "verify you", "not a bot", "not a robot", "http error 412", "http 412", "风控", "验证", "-352", "-412") {
            return SiteFailure(reason: .verification)
        }
        if has("not_authenticated", "login_required", "permission_denied", "sign in", "login required", "会员专属", "需要登录") {
            return SiteFailure(reason: .login)
        }
        if has("not_found", "http error 404", "http 404", "video unavailable", "视频不存在", "已经删除") {
            return SiteFailure(reason: .unavailable)
        }
        if has("timed out", "timeout", "超时", "curl: (28)") { return SiteFailure(reason: .timeout) }
        if has("network_error", "curl: (6)", "curl: (7)", "network is unreachable", "connection refused", "could not resolve host", "failed to resolve") {
            return SiteFailure(reason: .network)
        }
        if value.hasPrefix("bili ·"), has("modulenotfounderror", "importerror") { return SiteFailure(reason: .setup) }
        return nil
    }
}

/// Owned by the panel, shared between its jobs and player. Only public search
/// results live here, never credentials, media URLs or failed/empty responses.
final class SiteSession: @unchecked Sendable {
    private struct Search: Hashable {
        let site: Site
        let phrase: String
        let longest: Double?
    }
    private let lock = NSLock()
    private let now: () -> TimeInterval
    private var paused: [Site: (until: TimeInterval, error: SiteFailure)] = [:]
    private var cache: [Search: (expires: TimeInterval, songs: [Song])] = [:]

    // Only the public fields selected by bili_media. Stream URLs live for one request.
    private var details: [String: (expires: TimeInterval, info: Object)] = [:]

    func biliInfo(_ id: String) -> Object? {
        lock.withLock {
            guard let entry = details[id], entry.expires > now() else { return nil }
            return entry.info
        }
    }

    func rememberBili(_ id: String, _ info: Object) {
        lock.withLock {
            if details.count >= 32, let oldest = details.min(by: { $0.value.expires < $1.value.expires }) {
                details[oldest.key] = nil
            }
            details[id] = (now() + 120, info)
        }
    }

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    func perform<T>(_ site: Site, _ action: () throws -> T) throws -> T {
        if let pause = lock.withLock({ paused[site] }), pause.until > now() { throw pause.error }
        do { return try action() } catch {
            if error is CancellationError { throw error }
            guard let failure = error as? SiteFailure ?? SiteFailure.parse(error.localizedDescription) else { throw error }
            if let delay = failure.cooldown {
                let until = now() + delay
                lock.withLock {
                    if until > (paused[site]?.until ?? 0) { paused[site] = (until, failure) }
                }
            }
            throw failure
        }
    }

    func search(_ site: Site, phrase: String, longest: Double?, _ action: () throws -> [Song]) throws -> [Song] {
        let key = Search(site: site, phrase: phrase, longest: longest)
        if let hit = lock.withLock({ cache[key] }), hit.expires > now() { return hit.songs }
        let songs = try perform(site, action)
        if !songs.isEmpty {
            lock.withLock {
                if cache.count >= 128, let oldest = cache.min(by: { $0.value.expires < $1.value.expires }) {
                    cache[oldest.key] = nil
                }
                cache[key] = (now() + 120, songs)
            }
        }
        return songs
    }
}
