import Foundation

/// `betterlink license status | activate <key> | deactivate`: the same
/// license the General page's betterlink Pro section shows. Polar is asked
/// only by activate and deactivate (and the weekly check the app makes).
public enum ProAgent {
    public static let commands = ["license.status", "license.activate", "license.deactivate"]

    /// What the commands need from outside, so tests can stand in for Polar.
    public struct Context {
        public var defaults: UserDefaults
        public var edition: ProEdition
        public var now: Date
        public var model: String
        public var activate: (String, String) -> Result<ProLicenseRecord, PolarLicense.Failure>
        public var deactivate: (ProLicenseRecord) -> Bool
        public var validate: (ProLicenseRecord) -> Result<ProLicenseRecord, PolarLicense.Failure>

        public init(defaults: UserDefaults, edition: ProEdition, now: Date = Date(), model: String,
                    activate: @escaping (String, String) -> Result<ProLicenseRecord, PolarLicense.Failure> = { PolarLicense.activate(key: $0, model: $1) },
                    deactivate: @escaping (ProLicenseRecord) -> Bool = { PolarLicense.deactivate($0) },
                    validate: @escaping (ProLicenseRecord) -> Result<ProLicenseRecord, PolarLicense.Failure> = { PolarLicense.validate($0) }) {
            self.defaults = defaults; self.edition = edition; self.now = now; self.model = model
            self.activate = activate; self.deactivate = deactivate; self.validate = validate
        }
    }

    public struct Refusal: Error, Equatable { public let message: String }

    public static func run(_ command: String, input: [String: Any], context c: Context) -> Result<[String: Any], Refusal> {
        var state = ProLicense.load(c.defaults)
        switch command {
        case "license.status":
            return .success(describe(state, c))
        case "license.activate":
            switch c.edition {
            case .source:
                return .failure(Refusal(message: "This betterlink was built from source, so Pro is already on. A key is only for the download from betterlink.dev."))
            case .included:
                return .failure(Refusal(message: "This betterlink came from GitHub or Homebrew, so Pro is already on. A key is only for the download from betterlink.dev."))
            case .website: break
            }
            guard let raw = input["key"] as? String, let key = PolarLicense.cleanKey(raw) else {
                return .failure(Refusal(message: "Give key: the license key from your purchase email."))
            }
            switch PolarLicense.activation(of: key, current: state.license, validate: c.validate, activate: { c.activate($0, c.model) }) {
            case .success(let record):
                // A key moved from another one frees the old activation first.
                if let old = state.license, old.key != record.key { _ = c.deactivate(old) }
                state.license = record
                ProLicense.save(state, in: c.defaults)
                return .success(describe(state, c))
            case .failure(let f):
                return .failure(Refusal(message: f.message))
            }
        case "license.deactivate":
            guard let record = state.license else { return .failure(Refusal(message: "No license key is active on this Mac.")) }
            let freed = c.deactivate(record)
            state.license = nil
            ProLicense.save(state, in: c.defaults)
            var out = describe(state, c)
            if !freed {
                out["note"] = "Removed from this Mac, but Polar couldn't be reached to free its slot. Free it in your Polar customer portal if the key runs out of Macs."
            }
            return .success(out)
        default:
            return .failure(Refusal(message: "Unknown license command \(command)."))
        }
    }

    static func describe(_ state: ProState, _ c: Context) -> [String: Any] {
        let access = ProLicense.access(state, now: c.now, edition: c.edition)
        var out: [String: Any] = [
            "access": access.kind,
            "pro": access.isPro,
            "summary": access.summary,
            "proFeatures": ProFeature.allCases.map(\.title),
            "standardSidebarProfiles": ProLicense.standardSidebarProfiles,
            "buy": ProLicense.buyURL.absoluteString,
        ]
        if case .trial(let days) = access { out["trialDaysLeft"] = days }
        if let l = state.license {
            var license: [String: Any] = ["key": l.shownKey, "checked": ISO8601DateFormatter().string(from: l.validatedAt)]
            if let e = l.email { license["email"] = e }
            out["license"] = license
        }
        return out
    }
}
