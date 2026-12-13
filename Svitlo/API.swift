import Foundation

// Відповідь GET /api/v1/now/{черга} (див. src/api.js)
struct NowResponse: Decodable {
    let queue: String
    let now: String
    let light: Bool?          // true — світло є, false — немає, nil — графіка ще нема
    let status: String        // on | off | unknown
    let text: String
    let next: NextChange?
    let today: [Outage]?      // nil — графік не опубліковано, [] — відключень немає
    let tomorrow: [Outage]?
    let checked: Checked?
    let updated: String?
    let source: String?
}

struct NextChange: Decodable {
    let at: String            // ISO з київським зсувом
    let time: String          // «ГГ:ХХ»
    let tomorrow: Bool
    let light: Bool?
    let inMinutes: Int

    var date: Date? { APIDates.parse(at) }
}

struct Outage: Decodable, Identifiable, Hashable {
    let from: String
    let to: String
    let minutes: Int
    var id: String { from + "-" + to }
}

struct Checked: Decodable {
    let correctedFromOblenergo: Bool
    let byAI: Bool
    let mayBeInaccurate: Bool
}

enum APIDates {
    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}

enum APIError: LocalizedError {
    case noKey
    case badKey
    case rateLimited
    case server(Int, String?)
    case badURL

    var errorDescription: String? {
        switch self {
        case .noKey: return "Додайте API-ключ у налаштуваннях."
        case .badKey: return "Сервер не прийняв ключ. Перевірте його в налаштуваннях."
        case .rateLimited: return "Забагато запитів. Спробуйте за кілька хвилин."
        case .server(let code, let msg): return "Помилка сервера \(code)" + (msg.map { ": \($0)" } ?? "")
        case .badURL: return "Неправильна адреса сервера."
        }
    }
}

struct SvitloAPI {
    static let defaultBase = "https://svitlo.svitlo-hm.workers.dev"
    static let queues = ["1.1", "1.2", "2.1", "2.2", "3.1", "3.2", "4.1", "4.2", "5.1", "5.2", "6.1", "6.2"]

    var base: String
    var key: String

    func now(queue: String) async throws -> NowResponse {
        guard !key.isEmpty else { throw APIError.noKey }
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + "/api/v1/now/" + queue) else { throw APIError.badURL }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return try JSONDecoder().decode(NowResponse.self, from: data)
        case 401: throw APIError.badKey
        case 429: throw APIError.rateLimited
        default:
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError.server(code, msg)
        }
    }
}
