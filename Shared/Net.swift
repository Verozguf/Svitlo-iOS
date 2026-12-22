import Foundation

/// Мережа для приватного (код датчика, адреса): нічого не пишеться на диск — ні кеш, ні cookies,
/// і жоден запит не «висить» довше 25 с.
enum Net {
    static let priv: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 25
        return URLSession(configuration: c)
    }()

    /// Запит із кодом датчика. Код іде лише на наш сервер: переспрямування на іншу адресу не виконуємо.
    static func power(_ key: String) async -> Data? {
        guard let url = URL(string: SITE + "/api/power") else { return nil }
        var req = URLRequest(url: url)
        // код може бути кирилицею, а заголовок — лише латиниця: кодуємо, як і сайт (encodeURIComponent)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        req.setValue(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key, forHTTPHeaderField: "x-power-key")
        guard let r = try? await priv.data(for: req, delegate: NoRedirect()),
              (r.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return r.0
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
