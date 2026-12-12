import Foundation

// MARK: - Canned state (actor-isolated for Swift 6 Sendable correctness)

actor MockStore {
    var containers: [ContainerSummary] = MockContainerRuntime.seedContainers
    var images: [ImageSummary] = MockContainerRuntime.seedImages
    var volumes: [VolumeSummary] = MockContainerRuntime.seedVolumes
    var networks: [NetworkSummary] = MockContainerRuntime.seedNetworks
    var dnsDomains: [String] = ["dev.local", "test"]
    var registryLogins: [RegistryLogin] = [
        RegistryLogin(
            host: "ghcr.io", username: "demo-user",
            created: Date(timeIntervalSince1970: 1_790_000_000), modified: Date(timeIntervalSince1970: 1_790_000_000)),
        RegistryLogin(
            host: RegistryHost.dockerHub, username: "demo",
            created: Date(timeIntervalSince1970: 1_785_000_000), modified: Date(timeIntervalSince1970: 1_785_000_000)),
    ]
    var settings: ContainerSystemSettings = .mock
    var builder: BuilderStatus? = MockContainerRuntime.seedBuilder
    /// Unpacked copies of other platforms, by image reference (see `prunePreview`).
    var otherPlatforms: [String: [String]] = [
        "docker.io/library/redis:7": ["linux/amd64", "linux/arm/v7", "linux/s390x"],
    ]

    func removePlatforms(of reference: String) { otherPlatforms[reference] = nil }

    func setBuilder(_ builder: BuilderStatus?) { self.builder = builder }

    func setDNSDomains(_ domains: [String]) { dnsDomains = domains.sorted() }
    func setSettings(_ settings: ContainerSystemSettings) { self.settings = settings }

    func list() -> [ContainerSummary] { containers }
    func listImages() -> [ImageSummary] { images }

    /// Inserts `container` into the store, or replaces an existing entry with the same id.
    func add(_ container: ContainerSummary) {
        if let idx = containers.firstIndex(where: { $0.id == container.id }) {
            containers[idx] = container
        } else {
            containers.append(container)
        }
    }

    func start(id: String) {
        containers = containers.map { c in
            guard c.id == id else { return c }
            var m = c
            m.state = .running
            m.status = "Up Less than a second"
            m.startedAt = Date()
            return m
        }
    }

    func stop(id: String) {
        containers = containers.map { c in
            guard c.id == id else { return c }
            var m = c
            m.state = .stopped
            m.status = "Exited (0)"
            m.cpuText = nil
            m.memoryText = nil
            return m
        }
    }

    func kill(id: String) {
        containers = containers.map { c in
            guard c.id == id else { return c }
            var m = c
            m.state = .exited
            m.status = "Exited (137)"
            m.cpuText = nil
            m.memoryText = nil
            return m
        }
    }

    func delete(id: String) {
        containers.removeAll { $0.id == id }
    }

    func deleteImage(reference: String) {
        images.removeAll { $0.reference == reference }
    }

    /// Adds `image`, replacing one with the same reference.
    func addImage(_ image: ImageSummary) {
        images.removeAll { $0.reference == image.reference }
        images.append(image)
    }

    /// What `saveImages` "wrote", by file, so `loadImages` can read it back.
    var savedArchives: [URL: [String]] = [:]

    func recordArchive(_ references: [String], at url: URL) {
        savedArchives[url] = references
    }

    /// Removes untagged images that no container uses and returns the bytes reclaimed.
    func pruneImages(containerRefs: Set<String>) -> Int64 {
        var reclaimedBytes: Int64 = 0
        images.removeAll { image in
            guard image.tag == nil, !containerRefs.contains(image.reference) else { return false }
            reclaimedBytes += image.sizeBytes ?? 0
            return true
        }
        return reclaimedBytes
    }

    /// Volumes, with `usedBy` limited to the containers that still exist.
    func listVolumes() -> [VolumeSummary] {
        let ids = Set(containers.map(\.id))
        return volumes.map { volume in
            var volume = volume
            volume.usedBy = volume.usedBy.filter(ids.contains)
            return volume
        }
    }

    /// Networks, with members limited to the containers that still exist and an
    /// address only for the running ones.
    func listNetworks() -> [NetworkSummary] {
        let byID = Dictionary(containers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return networks.map { network in
            var network = network
            network.members = network.members.compactMap { member in
                guard let container = byID[member.containerID] else { return nil }
                return NetworkSummary.Member(
                    containerID: member.containerID,
                    ipv4Address: container.state == .running ? member.ipv4Address : nil
                )
            }
            return network
        }
    }

    func createNetwork(name: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) throws {
        guard !networks.contains(where: { $0.name == name }) else {
            throw ContainerRuntimeError.requestFailed(message: "network '\(name)' already exists")
        }
        let third = 64 + networks.count + 1
        let subnet = ipv4Subnet ?? "192.168.\(third).0/24"
        let base = subnet.split(separator: "/").first.map(String.init) ?? subnet
        networks.append(NetworkSummary(
            name: name, mode: mode, ipv4Subnet: subnet,
            ipv4Gateway: base.split(separator: ".").dropLast().joined(separator: ".") + ".1",
            ipv6Subnet: nil, createdAt: Date(), labels: [:], isBuiltin: false, members: []
        ))
    }

    func deleteNetwork(name: String) throws {
        guard let network = listNetworks().first(where: { $0.name == name }) else {
            throw ContainerRuntimeError.notFound(id: name)
        }
        guard !network.isBuiltin else {
            throw ContainerRuntimeError.requestFailed(message: "\(name) is the built-in network and can't be deleted")
        }
        guard !network.isInUse else {
            throw ContainerRuntimeError.requestFailed(message: "network \(name) has containers attached")
        }
        networks.removeAll { $0.name == name }
    }

    /// Signs in unless the password is `wrong`; replaces an existing login for `host`.
    func signIn(host: String, username: String, password: String) throws {
        guard password != "wrong" else {
            throw ContainerRuntimeError.requestFailed(message: RegistryLoginErrors.wrongCredentials(host: host))
        }
        let now = Date()
        let created = registryLogins.first { $0.host == host }?.created ?? now
        registryLogins.removeAll { $0.host == host }
        registryLogins.append(RegistryLogin(host: host, username: username, created: created, modified: now))
        registryLogins.sort { $0.host < $1.host }
    }

    func signOut(host: String) {
        registryLogins.removeAll { $0.host == host }
    }

    /// What the demo registry has for each tag: an update for postgres:17, the same
    /// image for other pulled tags.
    var registryUpdates = MockContainerRuntime.seedRegistryUpdates

    func checkUpdate(reference: String) throws -> ImageUpdateCheck {
        guard let image = images.first(where: { $0.reference == reference }) else {
            throw ContainerRuntimeError.notFound(id: reference)
        }
        let outcome: ImageUpdateCheck.Outcome = registryUpdates[reference].map { $0 != image.digest } == true
            ? .updateAvailable : .upToDate
        return ImageUpdateCheck(localDigest: image.digest, outcome: outcome, checkedAt: Date())
    }

    /// "Pulls" `reference`: its image takes the registry's digest.
    func pullUpdate(reference: String) {
        guard let digest = registryUpdates[reference],
              let index = images.firstIndex(where: { $0.reference == reference }) else { return }
        images[index].digest = digest
    }

    /// Points the container at the current digest of its image and restarts it if it ran.
    func recreate(id: String) throws {
        guard let index = containers.firstIndex(where: { $0.id == id }) else {
            throw ContainerRuntimeError.notFound(id: id)
        }
        let reference = containers[index].imageReference
        containers[index].imageDigest = images.first { $0.reference == reference }?.digest
        containers[index].createdAt = Date()
    }

    func createVolume(name: String) throws {
        guard !volumes.contains(where: { $0.name == name }) else {
            throw ContainerRuntimeError.requestFailed(message: "volume '\(name)' already exists")
        }
        volumes.append(VolumeSummary(
            name: name, driver: "local", format: "ext4",
            source: "/Users/demo/Library/Application Support/com.apple.container/volumes/\(name)/volume.img",
            createdAt: Date(), labels: [:], isAnonymous: false, sizeBytes: 3_100_000, usedBy: []
        ))
    }

    func deleteVolume(name: String) throws {
        guard let volume = listVolumes().first(where: { $0.name == name }) else {
            throw ContainerRuntimeError.notFound(id: name)
        }
        guard !volume.isInUse else {
            throw ContainerRuntimeError.requestFailed(
                message: "volume '\(name)' is currently in use and cannot be accessed by another container, or deleted"
            )
        }
        volumes.removeAll { $0.name == name }
    }
}

// MARK: - Mock runtime

/// Phase-1 mock that returns canned containers and simulates ~200 ms network latency.
/// Mutating actions (stop / kill / delete) update the in-memory store so the UI reacts.
final class MockContainerRuntime: ContainerRuntime {
    /// Exposed so `MockComposeRuntime` can add/start containers named `<project>-<service>`.
    let store = MockStore()

    fileprivate static let seedBuilder = BuilderStatus(
        state: .running,
        image: "ghcr.io/apple/container-builder-shim/builder:0.13.3",
        cpus: 2,
        memoryBytes: 2 << 30,
        address: "192.168.64.9",
        startedAt: Date().addingTimeInterval(-3_600)
    )

    // Seed data is static so it can be referenced before `self` is available.
    /// Images carry a digest; the containers record the digest of the image they
    /// were made from, except web, made before nginx:latest was pulled again (so it
    /// shows "newer image pulled").
    fileprivate static let seedImages: [ImageSummary] = rawSeedImages.map { image in
        var image = image
        image.digest = "sha256:" + image.id
        return image
    }

    fileprivate static let seedContainers: [ContainerSummary] = rawSeedContainers.map { container in
        var container = container
        container.imageDigest = container.name == "web"
            ? "sha256:0" + String(repeating: "1", count: 63)
            : seedImages.first { $0.reference == container.imageReference }?.digest
        return container
    }

    /// Tags whose registry has a newer image than this Mac, by reference: the new digest.
    fileprivate static let seedRegistryUpdates = [
        "docker.io/library/postgres:17": "sha256:" + String(repeating: "f", count: 64),
    ]

    private static let rawSeedContainers: [ContainerSummary] = {
        let now = Date()
        let cal = Calendar.current
        return [
            ContainerSummary(
                id: "a1b2c3d4e5f6",
                name: "web",
                image: "nginx:latest",
                state: .running,
                status: "Up 3 hours",
                command: "nginx -g 'daemon off;'",
                createdAt: cal.date(byAdding: .hour, value: -4, to: now),
                startedAt: cal.date(byAdding: .hour, value: -3, to: now),
                ports: "0.0.0.0:8080->80/tcp",
                cpuText: "0.4%",
                memoryText: "24.3 MB",
                imageReference: "docker.io/library/nginx:latest"
            ),
            ContainerSummary(
                id: "b2c3d4e5f6a1",
                name: "postgres",
                image: "postgres:17",
                state: .running,
                status: "Up 3 hours",
                command: "postgres",
                createdAt: cal.date(byAdding: .hour, value: -4, to: now),
                startedAt: cal.date(byAdding: .hour, value: -3, to: now),
                ports: "0.0.0.0:5432->5432/tcp",
                cpuText: "1.2%",
                memoryText: "512.0 MB",
                imageReference: "docker.io/library/postgres:17"
            ),
            ContainerSummary(
                id: "c3d4e5f6a1b2",
                name: "redis",
                image: "redis:7",
                state: .running,
                status: "Up 2 hours",
                command: "redis-server",
                createdAt: cal.date(byAdding: .hour, value: -3, to: now),
                startedAt: cal.date(byAdding: .hour, value: -2, to: now),
                ports: "0.0.0.0:6379->6379/tcp",
                cpuText: "0.1%",
                memoryText: "8.7 MB",
                imageReference: "docker.io/library/redis:7"
            ),
            ContainerSummary(
                id: "d4e5f6a1b2c3",
                name: "worker",
                image: "alpine:3",
                state: .stopped,
                status: "Exited (0) 30 minutes ago",
                command: "/bin/sh -c 'run-worker.sh'",
                createdAt: cal.date(byAdding: .hour, value: -2, to: now),
                startedAt: cal.date(byAdding: .minute, value: -90, to: now),
                ports: nil,
                cpuText: nil,
                memoryText: nil,
                imageReference: "docker.io/library/alpine:3"
            ),
            ContainerSummary(
                id: "e5f6a1b2c3d4",
                name: "old-migrate",
                image: "busybox:latest",
                state: .exited,
                status: "Exited (1) 2 days ago",
                command: "/bin/sh -c 'migrate.sh'",
                createdAt: cal.date(byAdding: .day, value: -3, to: now),
                startedAt: cal.date(byAdding: .day, value: -2, to: now),
                ports: nil,
                cpuText: nil,
                memoryText: nil,
                imageReference: "docker.io/library/busybox:latest"
            ),
        ]
    }()

    /// Seed images — one per distinct container image reference, plus one unused image
    /// so the future In-Use column shows both states.
    ///
    /// `isInUse` is `false` in the seeds; the view model computes it later by
    /// cross-referencing against the container list.
    private static let rawSeedImages: [ImageSummary] = {
        // Ages in whole days under a week, whole weeks or whole months: tables show
        // calendar-relative dates ("last week"), which other ages change with the weekday.
        let now = Date()
        let cal = Calendar.current
        return [
            ImageSummary(
                id: "a3ed12f5bc10d8f4e6a2c9b7e5d3f1a0b2c4e6d8f0a2b4c6e8d0f2a4b6c8e0",
                reference: "docker.io/library/nginx:latest",
                displayName: "nginx",
                tag: "latest",
                digestShort: "a3ed12f5bc10",
                createdAt: cal.date(byAdding: .day, value: -5, to: now),
                sizeBytes: 71_800_000,
                architectures: ["arm64"]
            ),
            ImageSummary(
                id: "b4fe23a6cd21e9f5f7b3d0c8f6e4a2b1c3d5e7f9b1c3e5a7c9e1b3d5f7a9c1",
                reference: "docker.io/library/postgres:17",
                displayName: "postgres",
                tag: "17",
                digestShort: "b4fe23a6cd21",
                createdAt: cal.date(byAdding: .weekOfYear, value: -2, to: now),
                sizeBytes: 432_000_000,
                architectures: ["arm64"]
            ),
            ImageSummary(
                id: "c5af34b7de32f0a6a8c4e1d9a7f5b3c2d4f6a8b0c2d4f6a8b0c2d4f6a8b0c2",
                reference: "docker.io/library/redis:7",
                displayName: "redis",
                tag: "7",
                digestShort: "c5af34b7de32",
                createdAt: cal.date(byAdding: .weekOfYear, value: -1, to: now),
                sizeBytes: 117_000_000,
                architectures: ["arm64"]
            ),
            ImageSummary(
                id: "d6b045c8ef43a1b7b9d5f2e0b8a6c4d3e5a7c9e1b3d5f7a9c1e3a5b7d9f1a3",
                reference: "docker.io/library/alpine:3",
                displayName: "alpine",
                tag: "3",
                digestShort: "d6b045c8ef43",
                createdAt: cal.date(byAdding: .weekOfYear, value: -3, to: now),
                sizeBytes: 3_800_000,
                architectures: ["arm64"]
            ),
            ImageSummary(
                id: "e7c156d9f054b2c8c0e6a3f1c9b7d5e4f6b8d0f2c4e6b8d0f2c4e6b8d0f2c4",
                reference: "docker.io/library/busybox:latest",
                displayName: "busybox",
                tag: "latest",
                digestShort: "e7c156d9f054",
                createdAt: cal.date(byAdding: .month, value: -2, to: now),
                sizeBytes: 2_100_000,
                architectures: ["arm64"]
            ),
            // A dangling image left behind by a rebuild, so Prune Images has
            // something to show.
            ImageSummary(
                id: "09e378f1b276d4e0e2a8c5b3e1d9f7a6b8c0e2d4f6a8c0e2d4f6a8c0e2d4f6",
                reference: "docker.io/library/node@sha256:09e378f1b276d4e0e2a8c5b3e1d9f7a6b8c0e2d4f6a8c0e2d4f6a8c0e2d4f6",
                displayName: "node",
                tag: nil,
                digestShort: "09e378f1b276",
                createdAt: cal.date(byAdding: .month, value: -1, to: now),
                sizeBytes: 389_500_000,
                architectures: ["arm64"]
            ),
            // One unused image — no container references this ref;
            // allows the future In-Use column to show both states.
            ImageSummary(
                id: "f8d267e0a165c3d9d1f7b4a2d0c8e6f5a7b9e1c3a5d7b9e1c3a5d7b9e1c3a5",
                reference: "docker.io/library/ubuntu:24.04",
                displayName: "ubuntu",
                tag: "24.04",
                digestShort: "f8d267e0a165",
                createdAt: cal.date(byAdding: .month, value: -3, to: now),
                sizeBytes: 29_900_000,
                architectures: ["arm64"]
            ),
        ]
    }()

    private static let fakeLogs: [String: String] = [
        "a1b2c3d4e5f6": """
            2025-06-10T08:00:00Z nginx/1.27.0: Starting nginx worker processes
            2025-06-10T08:00:01Z nginx: worker process started (pid 12)
            2025-06-10T08:01:22Z 192.168.1.5 - - [10/Jun/2025:08:01:22 +0000] "GET / HTTP/1.1" 200 615
            2025-06-10T08:02:05Z 192.168.1.5 - - [10/Jun/2025:08:02:05 +0000] "GET /health HTTP/1.1" 200 3
            2025-06-10T08:03:11Z 192.168.1.6 - - [10/Jun/2025:08:03:11 +0000] "POST /api/data HTTP/1.1" 201 44
            2025-06-10T09:15:00Z 192.168.1.7 - - [10/Jun/2025:09:15:00 +0000] "GET /metrics HTTP/1.1" 200 1024
            """,
        "b2c3d4e5f6a1": """
            2025-06-10T08:00:00Z PostgreSQL 17.0 on aarch64-unknown-linux-gnu
            2025-06-10T08:00:00Z LOG:  starting PostgreSQL 17.0 on aarch64-unknown-linux-gnu
            2025-06-10T08:00:01Z LOG:  listening on IPv4 address "0.0.0.0", port 5432
            2025-06-10T08:00:01Z LOG:  database system is ready to accept connections
            2025-06-10T08:05:33Z LOG:  checkpoint starting: time
            2025-06-10T08:05:34Z LOG:  checkpoint complete: wrote 3 buffers (0.0%)
            """,
        "c3d4e5f6a1b2": """
            2025-06-10T09:00:00Z 1:M 10 Jun 2025 09:00:00.000 # oO0OoO0Oo Redis is starting
            2025-06-10T09:00:00Z 1:M 10 Jun 2025 09:00:00.001 * Redis version=7.2.0, bits=64
            2025-06-10T09:00:00Z 1:M 10 Jun 2025 09:00:00.002 * Running mode=standalone, port=6379
            2025-06-10T09:00:00Z 1:M 10 Jun 2025 09:00:00.003 # Server initialized
            2025-06-10T09:00:00Z 1:M 10 Jun 2025 09:00:00.004 * Ready to accept connections
            """,
        "d4e5f6a1b2c3": """
            2025-06-10T10:00:00Z worker: starting up
            2025-06-10T10:00:01Z worker: connected to redis at redis:6379
            2025-06-10T10:00:01Z worker: waiting for jobs...
            2025-06-10T10:28:54Z worker: processed job id=9f3a cleanly, exit 0
            """,
        "e5f6a1b2c3d4": """
            2025-06-08T06:00:00Z migrate: starting schema migration v42
            2025-06-08T06:00:01Z migrate: connecting to postgres://postgres:5432/app
            2025-06-08T06:00:02Z migrate: ERROR: relation "users_v2" already exists
            2025-06-08T06:00:02Z migrate: exiting with status 1
            """,
    ]

    private static func fakeInspect(for container: ContainerSummary) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload: [String: String] = [
            "Id": container.id,
            "Name": container.name,
            "Image": container.image,
            "State": container.state.rawValue,
            "Status": container.status ?? "",
            "Command": container.command ?? "",
        ]
        let data = (try? encoder.encode(payload)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func fakeDetails(for container: ContainerSummary) -> ContainerDetails {
        let running = container.state == .running
        let parts = (container.command ?? "").split(separator: " ").map(String.init)
        return ContainerDetails(
            imageReference: container.imageReference ?? "docker.io/library/\(container.image)",
            imageDigest: "sha256:a2d49ea686c2adfe3c992e47dc3b5e7fa6e6b5055609400dc2ac0b2b4a4e7a10",
            platform: "linux/arm64/v8",
            runtimeHandler: "container-runtime-linux",
            executable: parts.first ?? "",
            arguments: Array(parts.dropFirst()),
            workingDirectory: "/",
            user: "0:0",
            terminal: false,
            stopSignal: nil,
            environment: ContainerDetails.keyValues(fromEnvironment: [
                "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                "NGINX_VERSION=1.27.0",
            ]),
            cpus: 4,
            memoryBytes: 1_073_741_824,
            storageBytes: nil,
            networks: [
                ContainerDetails.Network(
                    name: "default",
                    hostname: container.name,
                    ipv4Address: running ? "192.168.64.2/24" : nil,
                    ipv4Gateway: running ? "192.168.64.1" : nil,
                    ipv6Address: running ? "fd51:3109:27fb:6012:f80c:ff:fee4:63a1/64" : nil,
                    macAddress: "fa:0c:00:e4:63:a1",
                    mtu: 1280
                ),
            ],
            dns: ContainerDetails.DNS(nameservers: ["192.168.64.1"], domain: nil, searchDomains: [], options: []),
            publishedPorts: container.ports == nil ? [] : [
                ContainerDetails.PublishedPort(hostAddress: "127.0.0.1", hostPort: 8080, containerPort: 80, proto: "tcp"),
            ],
            publishedSockets: [],
            mounts: [
                ContainerDetails.Mount(kind: "volume", source: "\(container.name)-data", destination: "/data", options: []),
                ContainerDetails.Mount(kind: "bind", source: "/Users/me/site", destination: "/usr/share/nginx/html", options: ["ro"]),
            ],
            readOnlyRootFilesystem: false,
            labels: [ContainerDetails.KeyValue(key: "com.example.team", value: "web")],
            rosetta: false,
            ssh: false,
            virtualization: false,
            useInit: false,
            capabilitiesAdded: [],
            capabilitiesDropped: []
        )
    }

    private static func fakeImageInspect(for image: ImageSummary) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload: [String: String] = [
            "id": image.id,
            "reference": image.reference,
            "displayName": image.displayName,
            "tag": image.tag ?? "",
            "digestShort": image.digestShort,
            "sizeBytes": image.sizeBytes.map { String($0) } ?? "0",
        ]
        let data = (try? encoder.encode(payload)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// When this mock started, so its cumulative counters begin as if the containers
    /// had been up for an hour.
    private static let startDate = Date().addingTimeInterval(-3600)

    /// Stats with cumulative counters that grow at a gently varying rate, so CPU,
    /// network and disk graphs move like a real system's.
    private static var fakeStats: [ContainerStats] {
        let t = Date().timeIntervalSince(startDate)
        /// The integral of `base + swing·cos(2πt/period)`: always growing while base > swing.
        func total(_ base: Double, _ swing: Double, _ period: Double) -> Double {
            base * t + swing * period / (2 * .pi) * sin(2 * .pi * t / period)
        }
        func usec(_ cores: Double, _ swing: Double, _ period: Double) -> Int64 {
            Int64(total(cores, swing, period) * 1_000_000)
        }
        func bytes(_ perSecond: Double, _ swing: Double, _ period: Double) -> UInt64 {
            UInt64(max(0, total(perSecond, swing, period)))
        }
        return [
            ContainerStats(
                id: "a1b2c3d4e5f6",
                name: "web",
                cpuPercent: nil,
                cpuUsageUsec: usec(0.12, 0.08, 18),
                memoryUsageBytes: 24_900_000,
                memoryLimitBytes: 2_147_483_648,
                memoryText: "24.3 MB / 2.0 GB",
                networkText: "1.2 MB / 300 KB",
                blockIOText: "0 B / 0 B",
                networkRxBytes: bytes(42_000, 30_000, 14),
                networkTxBytes: bytes(180_000, 120_000, 14),
                blockReadBytes: bytes(2_000, 1_500, 25),
                blockWriteBytes: bytes(800, 600, 25),
                processCount: 5
            ),
            ContainerStats(
                id: "b2c3d4e5f6a1",
                name: "postgres",
                cpuPercent: nil,
                cpuUsageUsec: usec(0.45, 0.3, 30),
                memoryUsageBytes: 536_870_912,
                memoryLimitBytes: 4_294_967_296,
                memoryText: "512.0 MB / 4.0 GB",
                networkText: "4.5 MB / 1.1 MB",
                blockIOText: "88 MB / 12 MB",
                networkRxBytes: bytes(95_000, 60_000, 22),
                networkTxBytes: bytes(60_000, 40_000, 22),
                blockReadBytes: bytes(350_000, 250_000, 16),
                blockWriteBytes: bytes(520_000, 400_000, 11),
                processCount: 11
            ),
            ContainerStats(
                id: "c3d4e5f6a1b2",
                name: "redis",
                cpuPercent: nil,
                cpuUsageUsec: usec(0.05, 0.03, 12),
                memoryUsageBytes: 9_100_000,
                memoryLimitBytes: 2_147_483_648,
                memoryText: "8.7 MB / 2.0 GB",
                networkText: "220 KB / 85 KB",
                blockIOText: "0 B / 0 B",
                networkRxBytes: bytes(12_000, 8_000, 9),
                networkTxBytes: bytes(9_000, 6_000, 9),
                blockReadBytes: 0,
                blockWriteBytes: bytes(300, 200, 40),
                processCount: 4
            ),
        ]
    }

    // MARK: ContainerRuntime

    func listContainers() async throws -> [ContainerSummary] {
        try await Task.sleep(for: .milliseconds(200))
        return await store.list()
    }

    func inspect(id: String) async throws -> ContainerInspection {
        try await Task.sleep(for: .milliseconds(200))
        let containers = await store.list()
        guard let container = containers.first(where: { $0.id == id }) else {
            throw ContainerRuntimeError.notFound(id: id)
        }
        return ContainerInspection(json: Self.fakeInspect(for: container), details: Self.fakeDetails(for: container))
    }

    /// The canned log, plus a request line every 2 seconds for running containers so
    /// following can be seen. The offset counts lines rather than bytes.
    func readLog(id: String, source: LogSource, after offset: UInt64?, tail: Int) async throws -> LogChunk {
        try await Task.sleep(for: .milliseconds(100))
        guard let container = await store.list().first(where: { $0.id == id }) else {
            throw ContainerRuntimeError.notFound(id: id)
        }
        var lines: [String]
        switch source {
        case .boot:
            lines = Self.fakeBootLog
        case .output:
            lines = (Self.fakeLogs[id] ?? "").split(separator: "\n").map(String.init)
            if container.state == .running {
                let start = Self.logClockStart
                let count = Int(Date().timeIntervalSince(start) / 2)
                let paths = ["/", "/health", "/api/items", "/api/items/42", "/metrics"]
                let formatter = ISO8601DateFormatter()
                lines += (0..<count).map { tick in
                    let time = formatter.string(from: start.addingTimeInterval(Double(tick) * 2))
                    let path = paths[tick % paths.count]
                    return "\(time) 192.168.64.1 \"GET \(path) HTTP/1.1\" 200 \(120 + (tick * 37) % 900)"
                }
            }
        }
        let total = UInt64(lines.count)
        if let offset, offset <= total {
            return LogChunk(lines: Array(lines[Int(offset)...]), offset: total, restarted: false)
        }
        return LogChunk(lines: Array(lines.suffix(tail)), offset: total, restarted: offset != nil)
    }

    /// When the demo's generated log lines start.
    private static let logClockStart = Date()

    private static let fakeBootLog: [String] = [
        "[    0.000000] Booting Linux on physical CPU 0x0000000000 [0x610f0000]",
        "[    0.000000] Linux version 6.18.15 (root@buildkitsandbox) #1 SMP",
        "[    0.000000] Machine model: Apple Virtualization",
        "[    0.012411] virtio_blk virtio1: [vda] 1048576 512-byte logical blocks (537 MB/512 MiB)",
        "[    0.051230] EXT4-fs (vda): mounted filesystem with ordered data mode",
        "[    0.090117] vminitd: starting init process",
    ]

    func stats(id: String?) async throws -> [ContainerStats] {
        try await Task.sleep(for: .milliseconds(200))
        if let id {
            return Self.fakeStats.filter { $0.id == id }
        }
        return Self.fakeStats
    }

    func start(id: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.start(id: id)
    }

    func runContainer(_ request: ContainerRunRequest, progress: @escaping ImageProgressHandler) async throws -> String {
        guard !request.image.contains("missing") else { throw ContainerRuntimeError.notFound(id: request.image) }
        let id = request.name ?? UUID().uuidString.lowercased()
        if await store.list().contains(where: { $0.id == id }) {
            throw ContainerRuntimeError.requestFailed(message: "A container named \(id) already exists")
        }
        let reference = Self.normalizedReference(request.image)
        var state = ImageTransferProgress()
        if !(await store.listImages().contains { $0.reference == reference }) {
            state.apply([.description("Fetching image"), .setTotalSize(32_000_000)])
            for step in 1...4 {
                try await Task.sleep(for: .milliseconds(150))
                state.apply([.setSize(Int64(step) * 8_000_000)])
                progress(state)
            }
            await store.addImage(Self.image(reference: reference, sizeBytes: 32_000_000))
        }
        state.apply([.description("Starting container")])
        progress(state)
        try await Task.sleep(for: .milliseconds(300))
        let ports = request.publishedPorts.map { spec -> String in
            let parts = spec.split(separator: ":")
            let host = parts.dropLast().joined(separator: ":")
            let target = parts.last.map(String.init) ?? ""
            let proto = target.contains("/") ? "" : "/tcp"
            return "\(host.contains(":") || host.contains(".") ? host : "0.0.0.0:" + host)->\(target)\(proto)"
        }
        await store.add(ContainerSummary(
            id: id,
            name: id,
            image: ContainersViewModel.shortReference(reference),
            state: request.startAfterCreate ? .running : .stopped,
            status: request.startAfterCreate ? "Up Less than a second" : "Created",
            command: request.arguments.isEmpty ? nil : request.arguments.joined(separator: " "),
            createdAt: Date(),
            startedAt: request.startAfterCreate ? Date() : nil,
            ports: ports.isEmpty ? nil : ports.joined(separator: ", "),
            cpus: request.cpus.map(Int.init) ?? 4,
            imageReference: reference
        ))
        return id
    }

    func builderStatus() async throws -> BuilderStatus? {
        await store.builder
    }

    func startBuilder(progress: @escaping ImageProgressHandler) async throws {
        var state = ImageTransferProgress()
        state.apply([.description("Starting builder")])
        progress(state)
        try await Task.sleep(for: .milliseconds(300))
        var builder = await store.builder ?? Self.seedBuilder
        builder.state = .running
        builder.address = Self.seedBuilder.address
        builder.startedAt = Date()
        builder.isOutdated = false
        await store.setBuilder(builder)
    }

    func stopBuilder() async throws {
        try await Task.sleep(for: .milliseconds(200))
        guard var builder = await store.builder else { return }
        builder.state = .stopped
        builder.address = nil
        await store.setBuilder(builder)
    }

    func deleteBuilder() async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.setBuilder(nil)
    }

    func stop(id: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.stop(id: id)
    }

    func kill(id: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.kill(id: id)
    }

    func delete(id: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.delete(id: id)
    }

    /// Stopped containers with canned disk sizes, unused volumes, and untagged images
    /// unused by any container with their listed size.
    func prunePreview(_ kind: PruneKind) async throws -> PrunePreview {
        try await Task.sleep(for: .milliseconds(400))
        let containers = await store.list()
        let stopped = containers.filter { $0.state != .running }
        let containerCandidates = stopped.map {
            PruneCandidate(
                id: $0.id, category: .containers, name: $0.name, detail: $0.image,
                sizeBytes: Self.fakeDiskSizes[$0.id] ?? 268_435_456
            )
        }
        func volumeCandidates(deleting ids: Set<String>) async -> [PruneCandidate] {
            await store.listVolumes().compactMap { volume in
                let users = Set(volume.usedBy)
                guard users.isSubset(of: ids) else { return nil }
                let names = containers.filter { users.contains($0.id) }.map(\.name).sorted()
                let detail = names.isEmpty
                    ? (volume.isAnonymous ? "Anonymous" : nil)
                    : "Used by \(names.joined(separator: ", "))"
                return PruneCandidate(
                    id: volume.name, category: .volumes, name: volume.name,
                    detail: detail, sizeBytes: volume.sizeBytes, requires: users
                )
            }
        }
        func networkCandidates(deleting ids: Set<String>) async -> [PruneCandidate] {
            await store.listNetworks().compactMap { network in
                let users = Set(network.members.map(\.containerID))
                guard !network.isBuiltin, users.isSubset(of: ids) else { return nil }
                let names = containers.filter { users.contains($0.id) }.map(\.name).sorted()
                return PruneCandidate(
                    id: network.name, category: .networks, name: network.name,
                    detail: names.isEmpty ? network.ipv4Subnet : "Used by \(names.joined(separator: ", "))",
                    sizeBytes: nil, requires: users
                )
            }
        }
        let containerRefs = Set(containers.compactMap(\.imageReference))
        let imageCandidates = await store.listImages()
            .filter { $0.tag == nil && !containerRefs.contains($0.reference) }
            .map {
                PruneCandidate(
                    id: $0.reference, category: .images, name: $0.displayName,
                    detail: $0.digestShort, sizeBytes: $0.sizeBytes
                )
            }
        let images = await store.listImages()
        let platformCandidates = await store.otherPlatforms.sorted { $0.key < $1.key }.compactMap { reference, platforms in
            images.first { $0.reference == reference }.map {
                PruneCandidate(
                    id: reference, category: .platforms, name: $0.displayName,
                    detail: platforms.joined(separator: ", "), sizeBytes: Int64(platforms.count) * 96_468_992,
                    platforms: platforms
                )
            }
        }
        switch kind {
        case .stoppedContainers:
            return PrunePreview(kind: kind, candidates: containerCandidates)
        case .unusedVolumes:
            return PrunePreview(kind: kind, candidates: await volumeCandidates(deleting: []))
        case .unusedNetworks:
            return PrunePreview(kind: kind, candidates: await networkCandidates(deleting: []))
        case .danglingImages:
            return PrunePreview(kind: kind, candidates: imageCandidates + platformCandidates)
        case .unusedImages:
            let unused = await store.listImages()
                .filter { !containerRefs.contains($0.reference) }
                .map {
                    PruneCandidate(
                        id: $0.reference, category: .images, name: $0.displayName,
                        detail: $0.digestShort, sizeBytes: $0.sizeBytes
                    )
                }
            let deleting = Set(unused.map(\.id))
            return PrunePreview(kind: kind, candidates: unused + platformCandidates.filter { !deleting.contains($0.id) })
        case .everything:
            let deleting = Set(stopped.map(\.id))
            let volumes = await volumeCandidates(deleting: deleting)
            let networks = await networkCandidates(deleting: deleting)
            return PrunePreview(
                kind: kind, candidates: containerCandidates + volumes + networks + imageCandidates + platformCandidates)
        }
    }

    /// Disk space held by the seed containers, as `prunePreview` reports it.
    private static let fakeDiskSizes: [String: Int64] = [
        "d4e5f6a1b2c3": 1_412_000_000,
        "e5f6a1b2c3d4": 3_160_000_000,
    ]

    func startSystem() async throws {
        try await Task.sleep(for: .milliseconds(500))
        // No-op in mock — system is always "running"
    }

    func stopSystem() async throws {
        try await Task.sleep(for: .milliseconds(500))
        // No-op in mock
    }

    func systemStatus() async throws -> ContainerSystemStatus {
        try await Task.sleep(for: .milliseconds(200))
        return .running
    }

    func systemSettings() async throws -> ContainerSystemSettings {
        try await Task.sleep(for: .milliseconds(200))
        return await store.settings
    }

    /// Only the local DNS domain is kept; other edits are ignored.
    func updateSystemSettings(_ edits: [SystemSettingEdit]) async throws {
        try await Task.sleep(for: .milliseconds(200))
        var settings = await store.settings
        for case .localDNSDomain(let domain) in edits {
            settings.localDNSDomain = domain
            settings.configFileExists = true
            settings.hasUnappliedChanges = true
        }
        await store.setSettings(settings)
    }

    // MARK: - Disk usage and DNS

    func diskUsage() async throws -> DiskUsageSummary {
        try await Task.sleep(for: .milliseconds(300))
        let containers = await store.list()
        let images = await store.listImages()
        let volumes = await store.listVolumes()
        let imageBytes = images.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
        let danglingBytes = images.filter { $0.tag == nil }.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
        let volumeBytes = volumes.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
        let unusedVolumeBytes = volumes.filter { $0.usedBy.isEmpty }.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
        let stoppedBytes = Self.fakeDiskSizes.filter { id, _ in containers.contains { $0.id == id } }.values.reduce(0, +)
        let containerRefs = Set(containers.compactMap(\.imageReference))
        return DiskUsageSummary(
            images: .init(
                count: images.count,
                active: images.filter { containerRefs.contains($0.reference) }.count,
                sizeBytes: imageBytes,
                reclaimableBytes: danglingBytes
            ),
            containers: .init(
                count: containers.count,
                active: containers.filter { $0.state == .running }.count,
                sizeBytes: stoppedBytes + 2_310_000_000,
                reclaimableBytes: stoppedBytes
            ),
            volumes: .init(
                count: volumes.count,
                active: volumes.filter { !$0.usedBy.isEmpty }.count,
                sizeBytes: volumeBytes,
                reclaimableBytes: unusedVolumeBytes
            ),
            dataFolder: URL(filePath: NSHomeDirectory())
                .appending(path: "Library/Application Support/com.apple.container"),
            // A fixed size, so demo screenshots don't show the real drive's.
            volumeCapacityBytes: 494_384_795_648,
            volumeAvailableBytes: 301_000_000_000
        )
    }

    func listDNSDomains() async throws -> [String] {
        try await Task.sleep(for: .milliseconds(100))
        return await store.dnsDomains
    }

    func createDNSDomain(_ domain: String) async throws {
        try await Task.sleep(for: .milliseconds(400))
        guard LocalDNSDomains.isValid(domain) else {
            throw ContainerRuntimeError.requestFailed(message: "“\(domain)” isn't a valid domain name.")
        }
        var domains = await store.dnsDomains
        guard !domains.contains(domain) else {
            throw ContainerRuntimeError.requestFailed(message: "The domain \(domain) already exists.")
        }
        domains.append(domain)
        await store.setDNSDomains(domains)
    }

    func deleteDNSDomain(_ domain: String) async throws {
        try await Task.sleep(for: .milliseconds(400))
        await store.setDNSDomains(await store.dnsDomains.filter { $0 != domain })
    }

    func componentVersions() async -> ContainerComponentVersions {
        ContainerComponentVersions(
            services: "1.7.1", cli: "1.7.1", containerization: "0.54.0",
            kernel: "6.18.15-186", builder: "0.13.3"
        )
    }

    // MARK: - Image management

    func listImages() async throws -> [ImageSummary] {
        try await Task.sleep(for: .milliseconds(200))
        return await store.listImages()
    }

    /// Returns a small pretty-printed JSON blob and matching details for the given reference.
    /// Throws `.notFound(id:)` for unknown references, matching the real CLI behaviour.
    func inspectImage(reference: String) async throws -> ImageInspection {
        try await Task.sleep(for: .milliseconds(200))
        let images = await store.listImages()
        guard let image = images.first(where: { $0.reference == reference }) else {
            throw ContainerRuntimeError.notFound(id: reference)
        }
        let platforms = image.architectures.filter { $0 != "unknown" }.map {
            ImageDetails.Platform(name: "linux/\($0)", digest: "sha256:\(image.id)-\($0)", sizeBytes: image.sizeBytes ?? 0)
        }
        let details = ImageDetails(
            digest: "sha256:\(image.id)",
            platforms: platforms,
            configPlatform: platforms.first?.name,
            entrypoint: [],
            command: ["/bin/sh"],
            workingDirectory: "/",
            user: nil,
            stopSignal: nil,
            author: nil,
            layerCount: 1,
            environment: [.init(key: "PATH", value: "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")],
            labels: []
        )
        return ImageInspection(json: Self.fakeImageInspect(for: image), details: details)
    }

    /// Removes the image matching `reference` from the in-memory store.
    func deleteImage(reference: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.deleteImage(reference: reference)
    }

    func removeImagePlatforms(reference: String, platforms: [String]) async throws {
        try await Task.sleep(for: .milliseconds(200))
        await store.removePlatforms(of: reference)
    }

    /// Removes only untagged images not referenced by any container and returns the
    /// bytes reclaimed.
    func pruneImages() async throws -> Int64 {
        try await Task.sleep(for: .milliseconds(200))
        let containers = await store.list()
        let containerRefs = Set(containers.compactMap { $0.imageReference })
        return await store.pruneImages(containerRefs: containerRefs)
    }

    /// Adds the image with a made-up digest after a few progress steps. A reference
    /// containing "missing" fails as unknown to the registry.
    func pullImage(reference: String, progress: @escaping ImageProgressHandler) async throws -> String {
        let normalized = Self.normalizedReference(reference)
        guard !reference.contains("missing") else { throw ContainerRuntimeError.notFound(id: reference) }
        var state = ImageTransferProgress()
        state.apply([.description("Fetching image"), .setTotalSize(48_000_000)])
        for step in 1...4 {
            try await Task.sleep(for: .milliseconds(150))
            state.apply([.setSize(Int64(step) * 12_000_000)])
            progress(state)
        }
        state.apply([.description("Unpacking image"), .setTotalItems(3), .setItems(3)])
        progress(state)
        if await store.images.contains(where: { $0.reference == normalized }) {
            // Pulling a tag again only changes it when the demo registry has a newer image.
            await store.pullUpdate(reference: normalized)
        } else {
            await store.addImage(Self.image(reference: normalized, sizeBytes: 48_000_000))
        }
        return normalized
    }

    func tagImage(reference: String, as newReference: String) async throws -> String {
        try await Task.sleep(for: .milliseconds(150))
        guard let image = await store.listImages().first(where: { $0.reference == reference }) else {
            throw ContainerRuntimeError.notFound(id: reference)
        }
        let target = Self.normalizedReference(newReference)
        await store.addImage(Self.image(reference: target, sizeBytes: image.sizeBytes, digest: image.digestShort))
        return target
    }

    func pushImage(reference: String, progress: @escaping ImageProgressHandler) async throws {
        guard await store.listImages().contains(where: { $0.reference == reference }) else {
            throw ContainerRuntimeError.notFound(id: reference)
        }
        var state = ImageTransferProgress()
        state.apply([.description("Pushing image"), .setTotalItems(4)])
        for step in 1...4 {
            try await Task.sleep(for: .milliseconds(150))
            state.apply([.setItems(step)])
            progress(state)
        }
    }

    /// Records the archive instead of writing one: demo mode has no real image data.
    func saveImages(references: [String], to url: URL) async throws {
        try await Task.sleep(for: .milliseconds(200))
        let known = Set(await store.listImages().map(\.reference))
        if let missing = references.first(where: { !known.contains($0) }) {
            throw ContainerRuntimeError.notFound(id: missing)
        }
        await store.recordArchive(references, at: url)
    }

    /// Prints a short BuildKit-style log and adds the image. A target named "fail" fails
    /// the way a broken `RUN` step does.
    func buildImage(_ request: ImageBuildRequest, events: @escaping ImageBuildEventHandler) async throws -> String {
        let reference = Self.normalizedReference(request.tag)
        events(.step("Building"))
        let steps = [
            "[internal] load build definition from \(request.dockerfile.lastPathComponent)",
            "[internal] load .dockerignore",
            "[1/2] FROM docker.io/library/alpine:3.23",
            "[2/2] RUN apk add --no-cache curl",
            "exporting to oci image format",
        ]
        for (index, step) in steps.enumerated() {
            try await Task.sleep(for: .milliseconds(120))
            events(.output(Data(" => \(step)\n".utf8)))
            if request.target == "fail", index == 3 {
                events(.output(Data("ERROR: process \"/bin/sh -c apk add --no-cache curl\" did not complete successfully: exit code: 1\n".utf8)))
                throw ContainerRuntimeError.requestFailed(message: "failed to solve: exit code: 1")
            }
        }
        events(.step("Unpacking built image"))
        await store.addImage(Self.image(reference: reference, sizeBytes: 12_400_000))
        return reference
    }

    func loadImages(from url: URL, progress: @escaping ImageProgressHandler) async throws -> [String] {
        try await Task.sleep(for: .milliseconds(200))
        guard let references = await store.savedArchives[url] else {
            throw ContainerRuntimeError.requestFailed(message: "\(url.lastPathComponent) isn't an image archive")
        }
        progress(ImageTransferProgress(step: "Unpacking image", totalItems: references.count))
        for reference in references where !(await store.listImages().contains { $0.reference == reference }) {
            await store.addImage(Self.image(reference: reference, sizeBytes: 10_000_000))
        }
        return references
    }

    /// `alpine` → `docker.io/library/alpine:latest`, roughly as the container system does.
    nonisolated static func normalizedReference(_ reference: String) -> String {
        var ref = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstComponent = ref.split(separator: "/").first.map(String.init) ?? ref
        let hasRegistry = ref.contains("/") && (firstComponent.contains(".") || firstComponent.contains(":") || firstComponent == "localhost")
        if !hasRegistry {
            ref = (ref.contains("/") ? "docker.io/" : "docker.io/library/") + ref
        }
        let lastComponent = ref.split(separator: "/").last.map(String.init) ?? ref
        if !lastComponent.contains(":"), !ref.contains("@") { ref += ":latest" }
        return ref
    }

    private static func image(reference: String, sizeBytes: Int64?, digest: String? = nil) -> ImageSummary {
        let digest = digest ?? String(repeating: String(format: "%08x", abs(reference.hashValue) % 0xFFFF_FFFF), count: 8)
        let lastComponent = reference.split(separator: "/").last.map(String.init) ?? reference
        let parts = lastComponent.split(separator: ":", maxSplits: 1).map(String.init)
        var name = reference.replacingOccurrences(of: "docker.io/library/", with: "")
        if let colon = name.lastIndex(of: ":"), !name[colon...].contains("/") { name = String(name[..<colon]) }
        return ImageSummary(
            id: reference,
            reference: reference,
            displayName: name,
            tag: parts.count > 1 ? parts[1] : nil,
            digestShort: String(digest.prefix(12)),
            createdAt: Date(),
            sizeBytes: sizeBytes,
            architectures: ["arm64"]
        )
    }

    // MARK: - Volume management

    func listVolumes() async throws -> [VolumeSummary] {
        try await Task.sleep(for: .milliseconds(200))
        return await store.listVolumes()
    }

    func createVolume(name: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await store.createVolume(name: name)
    }

    func deleteVolume(name: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await store.deleteVolume(name: name)
    }

    // MARK: - Network management

    func listNetworks() async throws -> [NetworkSummary] {
        try await Task.sleep(for: .milliseconds(200))
        return await store.listNetworks()
    }

    func createNetwork(name: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await store.createNetwork(name: name, mode: mode, ipv4Subnet: ipv4Subnet)
    }

    func deleteNetwork(name: String) async throws {
        try await Task.sleep(for: .milliseconds(200))
        try await store.deleteNetwork(name: name)
    }

    func listRegistryLogins() async throws -> [RegistryLogin] {
        await store.registryLogins.sorted { $0.host < $1.host }
    }

    func signInToRegistry(host: String, username: String, password: String) async throws {
        try await Task.sleep(for: .milliseconds(400))
        try await store.signIn(host: host, username: username, password: password)
    }

    func signOutOfRegistry(host: String) async throws {
        try await Task.sleep(for: .milliseconds(100))
        await store.signOut(host: host)
    }

    func checkImageUpdate(reference: String, allowKeychainPrompt: Bool) async throws -> ImageUpdateCheck {
        try await Task.sleep(for: .milliseconds(150))
        return try await store.checkUpdate(reference: reference)
    }

    func recreateContainer(
        id: String, pullFirst: Bool,
        phase: @escaping @Sendable (ContainerRecreation.Phase) -> Void,
        progress: @escaping ImageProgressHandler
    ) async throws {
        guard let container = await store.containers.first(where: { $0.id == id }) else {
            throw ContainerRuntimeError.notFound(id: id)
        }
        if pullFirst, let reference = container.imageReference {
            phase(.pulling)
            var update = ImageTransferProgress()
            update.apply([.description("Fetching image"), .setTotalSize(40_000_000)])
            for done in stride(from: 10_000_000, through: 40_000_000, by: 10_000_000) {
                try await Task.sleep(for: .milliseconds(150))
                update.apply([.setSize(Int64(done))])
                progress(update)
            }
            await store.pullUpdate(reference: reference)
        }
        try Task.checkCancellation()
        phase(.preparing)
        if container.state == .running {
            phase(.stopping)
            try await Task.sleep(for: .milliseconds(200))
        }
        phase(.replacing)
        try await Task.sleep(for: .milliseconds(200))
        try await store.recreate(id: id)
        if container.state == .running {
            phase(.starting)
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    // MARK: System page

    func systemInfo() async throws -> ContainerSystemInfo {
        ContainerSystemInfo(
            servicesVersion: "1.7.1",
            servicesCommit: "4d2c9e1",
            servicesBuild: "release",
            appRoot: URL(filePath: "/Users/demo/Library/Application Support/com.apple.container/"),
            installRoot: URL(filePath: "/usr/local/"),
            kernelFile: URL(filePath: "/Users/demo/Library/Application Support/com.apple.container/kernels/vmlinux-6.18.15-186"),
            kernelVersion: "6.18.15-186",
            kernelArguments: ["console=hvc0", "tsc=reliable"],
            properties: Self.demoProperties
        )
    }

    func systemLogs(last window: SystemLogWindow) async throws -> [SystemLogEntry] {
        let now = Date()
        let lines: [(TimeInterval, String, String, String, String)] = [
            (-240, "Default", "container-apiserver", "ContainerService", "container web bootstrapped"),
            (-238, "Info", "container-runtime-linux", "Sandbox", "starting vm for web with 4 cpus and 1 GiB"),
            (-180, "Default", "container-network-vmnet", "NetworkService", "allocated 192.168.64.4 for api"),
            (-95, "Error", "container-core-images", "ImagesHelper", "xpc client handler connection error [error=Connection invalid]"),
            (-30, "Default", "container-apiserver", "ContainerService", "container worker stopped"),
        ]
        return lines.enumerated().map { index, line in
            SystemLogEntry(
                id: index, date: now.addingTimeInterval(line.0), level: line.1,
                process: line.2, category: line.3, message: line.4
            )
        }
    }

    fileprivate static let demoProperties = """
        [build]
        cpus = 2
        image = "ghcr.io/apple/container-builder-shim/builder:0.8.0"
        memory = "2048MB"

        [container]
        cpus = 4
        memory = "1024MB"

        [dns]
        domain = "test"

        [kernel]
        binaryPath = "opt/kata/share/kata-containers/vmlinux-6.18.15-186"
        url = "https://github.com/kata-containers/kata-containers/releases/download/3.20.0/kata-static-3.20.0-arm64.tar.xz"

        [vminit]
        image = "ghcr.io/apple/containerization/vminit:0.26.5"
        """

    /// Demo networks: the built-in one, one shared by running containers and the
    /// stopped worker, one only the stopped old-migrate uses, and an unused one.
    fileprivate static let seedNetworks: [NetworkSummary] = {
        let now = Date()
        func date(_ value: Int, _ unit: Calendar.Component) -> Date? {
            Calendar.current.date(byAdding: unit, value: -value, to: now)
        }
        func member(_ id: String, _ address: String) -> NetworkSummary.Member {
            NetworkSummary.Member(containerID: id, ipv4Address: address)
        }
        return [
            NetworkSummary(
                name: "default", mode: .nat, ipv4Subnet: "192.168.64.0/24", ipv4Gateway: "192.168.64.1",
                ipv6Subnet: "fd7a:9f3c:41e2::/64", createdAt: date(2, .month),
                labels: ["com.apple.container.resource.role": "builtin"], isBuiltin: true,
                members: [member("a1b2c3d4e5f6", "192.168.64.2"), member("d4e5f6a1b2c3", "192.168.64.5")]
            ),
            NetworkSummary(
                name: "backend", mode: .nat, ipv4Subnet: "192.168.65.0/24", ipv4Gateway: "192.168.65.1",
                ipv6Subnet: nil, createdAt: date(2, .weekOfYear), labels: [:], isBuiltin: false,
                members: [member("b2c3d4e5f6a1", "192.168.65.2"), member("c3d4e5f6a1b2", "192.168.65.3")]
            ),
            NetworkSummary(
                name: "migrations", mode: .hostOnly, ipv4Subnet: "192.168.66.0/24", ipv4Gateway: "192.168.66.1",
                ipv6Subnet: nil, createdAt: date(1, .weekOfYear), labels: [:], isBuiltin: false,
                members: [member("e5f6a1b2c3d4", "192.168.66.2")]
            ),
            NetworkSummary(
                name: "staging", mode: .nat, ipv4Subnet: "192.168.67.0/24", ipv4Gateway: "192.168.67.1",
                ipv6Subnet: nil, createdAt: date(1, .month), labels: [:], isBuiltin: false, members: []
            ),
        ]
    }()

    /// Demo volumes: two used by running containers, one only by the stopped worker,
    /// one named and one anonymous volume nothing mounts.
    fileprivate static let seedVolumes: [VolumeSummary] = {
        let now = Date()
        func volume(_ name: String, _ age: Int, _ unit: Calendar.Component, size: Int64, usedBy: [String], anonymous: Bool = false) -> VolumeSummary {
            VolumeSummary(
                name: name, driver: "local", format: "ext4",
                source: "/Users/demo/Library/Application Support/com.apple.container/volumes/\(name)/volume.img",
                createdAt: Calendar.current.date(byAdding: unit, value: -age, to: now),
                labels: anonymous ? ["com.apple.container.resource.anonymous": ""] : [:],
                isAnonymous: anonymous, sizeBytes: size, usedBy: usedBy
            )
        }
        return [
            volume("pgdata", 2, .weekOfYear, size: 845_000_000, usedBy: ["b2c3d4e5f6a1"]),
            volume("redis-data", 2, .weekOfYear, size: 42_600_000, usedBy: ["c3d4e5f6a1b2"]),
            volume("worker-cache", 5, .day, size: 618_000_000, usedBy: ["d4e5f6a1b2c3"]),
            volume("uploads-backup", 1, .month, size: 2_240_000_000, usedBy: []),
            volume("7c1f0e5a-93b2-4d6e-a8f1-2b9c4e7d0a13", 3, .day, size: 96_000_000, usedBy: [], anonymous: true),
        ]
    }()
}

extension ContainerSystemSettings {
    /// The defaults of `container` 1.7.1 with no `config.toml`.
    static let mock = ContainerSystemSettings(
        containers: .init(cpus: 4, memoryBytes: 1 << 30, dnsDomain: nil, nameservers: [], searchDomains: [], dnsOptions: []),
        builder: .init(cpus: 2, memoryBytes: 2 << 30, rosetta: true, image: "ghcr.io/apple/container-builder-shim/builder:0.13.3"),
        machines: .init(cpus: 8, memoryBytes: 24 << 30, homeMount: .readWrite, nestedVirtualization: false),
        localDNSDomain: "test",
        networkSubnet: nil,
        networkSubnetV6: nil,
        registryDomain: "docker.io",
        configFileURL: URL(filePath: NSHomeDirectory()).appending(path: ".config/container/config.toml"),
        configFileExists: false,
        hasUnappliedChanges: false
    )
}
