import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Talks to Polar, which sells betterlink Pro, about one license key. These
/// are Polar's public customer-portal calls: they take only the key, so no
/// secret ships in the app. betterlink makes them only for a key someone
/// entered: activate once, validate about once a week, deactivate on request.
/// Nothing about links, rules, tabs or the Mac's name is sent.
public enum PolarLicense {
    /// Polar's id for the organization that sells betterlink. Public: it
    /// only says which seller a key belongs to.
    public static let organizationID = "b44520df-2d72-478a-a9b4-61a168867bbc"
    public static let api = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/")!
    /// The Polar API version every request asks for. Without it Polar answers
    /// with its current default, which changes on its own schedule (2027-01
    /// becomes the default on 2027-01-11), so the answers parsed below could
    /// change shape under a shipped app. Move it only after checking the new
    /// version's license key answers against `parseActivate`/`parseValidate`.
    public static let apiVersion = "2026-10"

    public enum Failure: Error, Equatable, Sendable {
        /// Polar says the key is unknown, revoked, disabled or expired.
        case invalidKey(String)
        /// Every activation the key allows is in use.
        case limitReached(String)
        /// No answer, or one that makes no sense: try again later.
        case unreachable(String)

        public var message: String {
            switch self {
            case .invalidKey(let d): return "Polar doesn't know this key, or it is no longer active. \(d)".trimmingCharacters(in: .whitespaces)
            case .limitReached(let d): return "This key is active on as many Macs as it allows. Deactivate it on another Mac first. \(d)".trimmingCharacters(in: .whitespaces)
            case .unreachable(let d): return "Couldn't reach Polar. \(d)".trimmingCharacters(in: .whitespaces)
            }
        }
    }

    /// Trims what a person pasted: spaces, line breaks, quotes.
    public static func cleanKey(_ raw: String) -> String? {
        let k = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`")))
        guard !k.isEmpty, k.count <= 200, !k.contains(where: \.isWhitespace) else { return nil }
        return k
    }

    /// The activation's name in the buyer's Polar portal: the kind of Mac,
    /// never its name or serial number.
    public static func label(model: String) -> String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? "betterlink on a Mac" : "betterlink on \(m)"
    }

    // MARK: Requests (pure)

    public static func request(_ path: String, body: [String: String]) -> URLRequest {
        var r = URLRequest(url: api.appendingPathComponent(path))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(apiVersion, forHTTPHeaderField: "Polar-Version")
        r.timeoutInterval = 20
        r.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return r
    }

    public static func activateRequest(key: String, label: String) -> URLRequest {
        request("activate", body: ["key": key, "organization_id": organizationID, "label": label])
    }

    public static func validateRequest(key: String, activationID: String) -> URLRequest {
        request("validate", body: ["key": key, "organization_id": organizationID, "activation_id": activationID])
    }

    public static func deactivateRequest(key: String, activationID: String) -> URLRequest {
        request("deactivate", body: ["key": key, "organization_id": organizationID, "activation_id": activationID])
    }

    // MARK: Answers (pure)

    static func detail(_ data: Data) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        if let d = o["detail"] as? String { return d }
        return ""
    }

    /// Whether a 404 is Polar saying it has no such key or activation: its own
    /// errors name themselves (`{"error": "ResourceNotFound", "detail": …}`).
    /// A 404 from anything between, or from an address Polar moved, says
    /// nothing about the key.
    static func isNotFound(_ status: Int, _ data: Data) -> Bool {
        guard status == 404, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return o["error"] is String && o["detail"] is String
    }

    /// An activate answer: the new record, or why not.
    public static func parseActivate(status: Int, data: Data, key: String, now: Date) -> Result<ProLicenseRecord, Failure> {
        switch status {
        case 200, 201:
            guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = o["id"] as? String, !id.isEmpty else { return .failure(.unreachable("Polar's answer had no activation.")) }
            let lk = o["license_key"] as? [String: Any]
            if let s = lk?["status"] as? String, s != "granted" { return .failure(.invalidKey("")) }
            let customer = lk?["customer"] as? [String: Any]
            return .success(ProLicenseRecord(key: key, activationID: id, email: customer?["email"] as? String, validatedAt: now))
        case 403:
            let d = detail(data)
            return d.lowercased().contains("limit") ? .failure(.limitReached("")) : .failure(.invalidKey(d))
        case 404 where isNotFound(status, data), 422:
            return .failure(.invalidKey(""))
        default:
            return .failure(.unreachable("Polar answered \(status)."))
        }
    }

    /// A validate answer: the record with a new check date, or why not. Only
    /// `.invalidKey` ends a license; anything else is tried again later.
    public static func parseValidate(status: Int, data: Data, record: ProLicenseRecord, now: Date) -> Result<ProLicenseRecord, Failure> {
        switch status {
        case 200:
            guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(.unreachable("Polar's answer made no sense."))
            }
            guard (o["status"] as? String) == "granted" else { return .failure(.invalidKey("")) }
            var r = record
            r.validatedAt = now
            if let email = (o["customer"] as? [String: Any])?["email"] as? String { r.email = email }
            return .success(r)
        case 404 where isNotFound(status, data):
            return .failure(.invalidKey(""))
        default:
            return .failure(.unreachable("Polar answered \(status)."))
        }
    }

    // MARK: Network

    /// Sends one request and waits for the answer. Used by the CLI and, off
    /// the main thread, by the app.
    public static func send(_ request: URLRequest, session: URLSession = .shared) -> (status: Int, data: Data)? {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse { box.value = (http.statusCode, data ?? Data()) }
            done.signal()
        }.resume()
        done.wait()
        return box.value
    }

    private final class Box: @unchecked Sendable { var value: (Int, Data)? }

    public static func activate(key: String, model: String, now: Date = Date()) -> Result<ProLicenseRecord, Failure> {
        guard let answer = send(activateRequest(key: key, label: label(model: model))) else { return .failure(.unreachable("")) }
        return parseActivate(status: answer.status, data: answer.data, key: key, now: now)
    }

    /// Puts `key` on this Mac. One that is on it already (`current`) is only
    /// checked, so it doesn't use up a second of the Macs the key allows; it
    /// is activated again when Polar no longer knows that activation.
    public static func activation(of key: String, current: ProLicenseRecord?,
                                  validate: (ProLicenseRecord) -> Result<ProLicenseRecord, Failure>,
                                  activate: (String) -> Result<ProLicenseRecord, Failure>) -> Result<ProLicenseRecord, Failure> {
        guard let current, current.key == key else { return activate(key) }
        let checked = validate(current)
        if case .failure(.invalidKey) = checked { return activate(key) }
        return checked
    }

    public static func validate(_ record: ProLicenseRecord, now: Date = Date()) -> Result<ProLicenseRecord, Failure> {
        guard let answer = send(validateRequest(key: record.key, activationID: record.activationID)) else { return .failure(.unreachable("")) }
        return parseValidate(status: answer.status, data: answer.data, record: record, now: now)
    }

    /// Frees this Mac's activation. True when Polar freed it or no longer
    /// knows it; the license is removed from this Mac either way.
    @discardableResult
    public static func deactivate(_ record: ProLicenseRecord) -> Bool {
        guard let answer = send(deactivateRequest(key: record.key, activationID: record.activationID)) else { return false }
        return answer.status == 204 || answer.status == 200 || isNotFound(answer.status, answer.data)
    }

    /// Checks the license again if it is due, and stores what Polar says:
    /// a new date when good, no license when Polar says it is revoked, and
    /// nothing changed when Polar can't be reached. Returns the new state.
    public static func refresh(_ state: ProState, now: Date = Date(),
                               check: (ProLicenseRecord) -> Result<ProLicenseRecord, Failure> = { PolarLicense.validate($0) }) -> ProState {
        guard ProLicense.needsValidation(state, now: now), let record = state.license else { return state }
        var s = state
        switch check(record) {
        case .success(let r): s.license = r
        case .failure(.invalidKey): s.license = nil
        case .failure: break
        }
        return s
    }
}
