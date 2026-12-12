import Foundation

// MARK: - ComposeProjectStore

/// Persists the list of registered compose-file paths in `UserDefaults`.
///
/// The store knows paths only — reparsing into `ComposeProject` values is the
/// view model's responsibility (happens on each refresh). This keeps the store
/// simple, synchronous, and easily testable.
///
/// **Defaults key**: `"composeProjectPaths"` (JSON-encoded `[String]`).
final class ComposeProjectStore: @unchecked Sendable {

    // MARK: - Configuration

    /// Also holds the app's other per-user lists (pinned containers, how images were
    /// built), so tests and demo mode keep those apart from the real ones too.
    let defaults: UserDefaults
    private static let key = "composeProjectPaths"
    private static let profilesKey = "composeActiveProfiles"

    // MARK: - Init

    /// Creates a store backed by the given `UserDefaults` instance.
    ///
    /// Pass a suite-named instance in tests so each suite starts clean without
    /// touching `UserDefaults.standard`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Public API

    /// Returns the currently registered compose-file paths in registration order.
    func paths() -> [String] {
        guard let data = defaults.data(forKey: Self.key),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else {
            return []
        }
        return decoded
    }

    /// Registers the compose file at `url`.
    ///
    /// Deduplicates by `standardizedFileURL.path` — adding the same file twice (even
    /// with different representations of the same path) is a no-op.
    func add(_ url: URL) {
        let canonical = url.standardizedFileURL.path
        var current = paths()
        guard !current.contains(canonical) else { return }
        current.append(canonical)
        save(current)
    }

    /// Removes the project whose `id` (absolute path) matches `id`.
    func remove(id: String) {
        let current = paths().filter { $0 != id }
        save(current)
        setActiveProfiles([], for: id)
    }

    /// The profiles turned on for the project `id` (its compose file's path).
    func activeProfiles(for id: String) -> [String] {
        allActiveProfiles()[id] ?? []
    }

    /// Saves the profiles turned on for the project `id`; an empty list forgets it.
    func setActiveProfiles(_ profiles: [String], for id: String) {
        var all = allActiveProfiles()
        all[id] = profiles.isEmpty ? nil : profiles
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Self.profilesKey)
        }
    }

    private func allActiveProfiles() -> [String: [String]] {
        guard let data = defaults.data(forKey: Self.profilesKey),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data)
        else { return [:] }
        return decoded
    }

    // MARK: - Private helpers

    private func save(_ paths: [String]) {
        if let data = try? JSONEncoder().encode(paths) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
