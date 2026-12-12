import ContainerAPIClient
import ContainerResource
import Containerization
import ContainerizationError
import ContainerizationOCI
import Foundation
import Security

// MARK: - Image update checks and recreating containers

extension ContainerAPIRuntime {

    /// Asks the image's registry which image its tag points at now (a manifest
    /// `HEAD`, which registries don't count as a pull) and compares that with the
    /// local image. Uses the saved registry login when there is one; with
    /// `allowKeychainPrompt` false a login macOS would first ask about is skipped,
    /// so a background check never shows a Keychain prompt.
    func checkImageUpdate(reference: String, allowKeychainPrompt: Bool) async throws -> ImageUpdateCheck {
        let config = try await request(id: reference) { try await systemConfig() }
        let local = try await request(id: reference) {
            try await ClientImage.get(reference: reference, containerSystemConfig: config)
        }
        let localDigest = local.digest
        let comparable = try await request(id: reference) {
            Self.comparableDigest(ownDigest: local.digest, index: try await local.index())
        }

        let outcome: ImageUpdateCheck.Outcome
        do {
            let parsed = try Reference.parse(reference)
            guard let domain = parsed.resolvedDomain, let tag = parsed.tag else {
                throw ContainerRuntimeError.requestFailed(message: "\(reference) has no registry and tag")
            }
            let target = URL(string: "https://\(domain)")
            let auth = try? await RegistryKeychain.lookup(host: domain, allowPrompt: allowKeychainPrompt)
            let client = RegistryClient(
                host: target?.host() ?? domain,
                scheme: RequestScheme.https.rawValue,
                port: target?.port,
                authentication: auth,
                retryOptions: .init(maxRetries: 1, retryInterval: 300_000_000, shouldRetry: { $0.status.code >= 500 })
            )
            let remote = try await client.resolve(name: parsed.path, tag: tag)
            outcome = remote.digest == comparable ? .upToDate : .updateAvailable
        } catch {
            outcome = .unavailable(Self.updateCheckFailure(error, signedIn: false))
        }
        return ImageUpdateCheck(localDigest: localDigest, outcome: outcome, checkedAt: Date())
    }

    /// The local digest a registry's would equal. When a tag points at a single
    /// manifest (not an index), the image store wraps it in an index of its own,
    /// marked `containerizationIndexIndirect`, so the image's own digest never
    /// matches; the manifest inside it does. (`ClientImage.resolved()` does this,
    /// but isn't public.)
    nonisolated static func comparableDigest(ownDigest: String, index: Index) -> String {
        guard let indirect = index.annotations?[AnnotationKeys.containerizationIndexIndirect],
              ["1", "true"].contains(indirect.lowercased()),
              let manifest = index.manifests.first
        else { return ownDigest }
        return manifest.digest
    }

    /// Why a registry couldn't say, in a line for the image's detail panel.
    nonisolated static func updateCheckFailure(_ error: any Error, signedIn: Bool) -> String {
        if let error = error as? RegistryClient.Error, case .invalidStatus(_, let status, _) = error {
            switch status.code {
            case 401, 403:
                return "The registry wants a login to answer. Sign in under Settings → Registries."
            case 404:
                return "The registry doesn't have this tag."
            default:
                return "The registry answered \(status.code) \(status.reasonPhrase)."
            }
        }
        return "Couldn't reach the registry: \(error.localizedDescription)"
    }

    /// Replaces the container with one made from the same settings and the newest
    /// image for its reference, like `docker compose up` does when an image changed:
    /// pulls the image first when `pullFirst`, stops the container if it runs,
    /// deletes it, creates it again under the same name and starts it if it was
    /// running. When creating fails, the old container is put back as it was.
    ///
    /// Everything the container was created with carries over (command, environment,
    /// ports, mounts, networks, resources, labels); files written inside it outside
    /// its volumes don't, as with any new container.
    func recreateContainer(
        id: String, pullFirst: Bool,
        phase: @escaping @Sendable (ContainerRecreation.Phase) -> Void,
        progress: @escaping ImageProgressHandler
    ) async throws {
        try await request(id: id) {
            let client = self.client
            let snapshot = try await client.get(id: id)
            let original = snapshot.configuration
            let wasRunning = snapshot.status == .running
            let reference = original.image.reference
            let config = try await systemConfig()

            // Pulling is the only step that may be cancelled: nothing is changed yet.
            if pullFirst, ImageUpdates.isCheckable(reference: reference) {
                phase(.pulling)
                // Only the platform this container runs, not every one the image offers.
                let platform = original.platform
                let tracker = ProgressTracker(progress)
                await tracker.send([.description("Fetching image")])
                let pulled = try await ClientImage.pull(
                    reference: reference, platform: platform, containerSystemConfig: config,
                    progressUpdate: tracker.handler
                )
                await tracker.send([.description("Unpacking image")])
                try await pulled.unpack(platform: platform, progressUpdate: tracker.handler)
            }
            try Task.checkCancellation()

            phase(.preparing)
            let image = try await ClientImage.get(reference: reference, containerSystemConfig: config)
            _ = try await image.getCreateSnapshot(platform: original.platform)
            var updated = original
            updated.image = ImageDescription(reference: reference, descriptor: image.descriptor)
            updated.creationDate = Date()
            let kernel = try await ClientKernel.getDefaultKernel(for: .current)
            try Task.checkCancellation()

            // From here on there's no stopping halfway: between deleting and creating,
            // the container wouldn't exist.
            if wasRunning {
                phase(.stopping)
                try await client.stop(id: id, opts: .default)
            }
            phase(.replacing)
            do {
                try await client.delete(id: id)
            } catch {
                // A container run with --rm deletes itself when it stops; only go on
                // when it's surely gone.
                guard await Self.isGone(id, client: client) else { throw error }
            }
            do {
                try await client.create(configuration: updated, options: .default, kernel: kernel)
            } catch {
                let restored = await Self.restore(original, kernel: kernel, start: wasRunning, client: client)
                throw ContainerRuntimeError.requestFailed(message: restored
                    ? "Couldn't create the new \(id): \(error.localizedDescription) The old one was put back."
                    : "Couldn't create the new \(id): \(error.localizedDescription) Putting the old one back failed too; run it again from its image.")
            }
            if wasRunning {
                phase(.starting)
                let process = try await client.bootstrap(id: id, stdio: [nil, nil, nil])
                try await process.start()
            }
        }
    }

    private nonisolated static func isGone(_ id: String, client: ContainerClient) async -> Bool {
        do {
            _ = try await client.get(id: id)
            return false
        } catch let error as ContainerizationError where error.isCode(.notFound) {
            return true
        } catch {
            return false
        }
    }

    /// Creates the original container again after its replacement failed; its image
    /// blobs are still there, since nothing cleans them up without being asked.
    private nonisolated static func restore(
        _ original: ContainerConfiguration, kernel: Kernel, start: Bool, client: ContainerClient
    ) async -> Bool {
        do {
            try await client.create(configuration: original, options: .default, kernel: kernel)
            if start {
                let process = try await client.bootstrap(id: original.id, stdio: [nil, nil, nil])
                try await process.start()
            }
            return true
        } catch {
            return false
        }
    }
}

extension RegistryKeychain {
    /// The saved login for `host`, read like `KeychainHelper.lookup`. Without
    /// `allowPrompt`, a login macOS would first ask about (one another program
    /// saved) fails instead of showing the prompt.
    static func lookup(host: String, allowPrompt: Bool) async throws -> any Authentication {
        try await Task.detached(priority: .utility) {
            var query: [String: Any] = [
                kSecClass as String: kSecClassInternetPassword,
                kSecAttrSecurityDomain as String: Constants.keychainID,
                kSecAttrServer as String: host,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecReturnAttributes as String: true,
                kSecReturnData as String: true,
            ]
            if !allowPrompt {
                query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
            }
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess,
                  let found = item as? [String: Any],
                  let username = found[kSecAttrAccount as String] as? String,
                  let data = found[kSecValueData as String] as? Data,
                  let password = String(data: data, encoding: .utf8)
            else {
                throw ContainerRuntimeError.requestFailed(message: "No readable login for \(host) (\(status))")
            }
            return BasicAuthentication(username: username, password: password) as any Authentication
        }.value
    }
}
