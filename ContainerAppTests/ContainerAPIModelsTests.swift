import ContainerizationError
import ContainerResource
import Foundation
import Testing
@testable import ContainerApp

// MARK: - Container and stats mapping

@Suite("Container API model mapping")
struct ContainerAPIModelsTests {

    // MARK: list-all.json (running container)

    @Test("Maps list-all.json: one running container")
    func mapListAllRunning() throws {
        let containers = try decodeFixture([ManagedContainer].self, named: "list-all")
            .map { $0.toContainerSummary() }

        #expect(containers.count == 1)

        let c = try #require(containers.first)
        #expect(c.id == "plan-test")
        #expect(c.name == "plan-test")          // name == id (no separate name field)
        #expect(c.state == .running)
        #expect(c.image == "alpine:latest")     // docker.io/library/ prefix stripped
        #expect(c.imageReference == "docker.io/library/alpine:latest")  // raw, unstripped
        #expect(c.createdAt != nil)
        #expect(c.startedAt != nil)
        #expect(c.command == "sleep 600")
        #expect(c.ports == nil)
    }

    // MARK: list-all-stopped.json (stopped container)

    @Test("Maps list-all-stopped.json: stopped state, startedAt retained")
    func mapListAllStopped() throws {
        let containers = try decodeFixture([ManagedContainer].self, named: "list-all-stopped")
            .map { $0.toContainerSummary() }

        #expect(containers.count == 1)

        let c = try #require(containers.first)
        #expect(c.state == .stopped)
        // startedDate is retained in the fixture after stopping
        #expect(c.startedAt != nil)
    }

    // MARK: list-all-ports.json (ports mapping)

    @Test("Maps list-all-ports.json: ports as 'hostPort->containerPort/proto'")
    func mapListAllPorts() throws {
        let containers = try decodeFixture([ManagedContainer].self, named: "list-all-ports")
            .map { $0.toContainerSummary() }

        let c = try #require(containers.first)
        #expect(c.id == "ports-test")
        #expect(c.state == .running)

        // hostAddress is "0.0.0.0" → omitted
        #expect(c.ports == "8080->80/tcp")
    }

    @Test("Published ports open on this Mac in the browser, TCP only")
    func publishedPortLinks() throws {
        let container = try #require(try decodeFixture([ManagedContainer].self, named: "list-all-ports").first)
        let port = try #require(container.toContainerDetails().publishedPorts.first)
        #expect(port.text == "8080->80/tcp")
        #expect(port.browserURL == URL(string: "http://localhost:8080"))

        let local = ContainerDetails.PublishedPort(hostAddress: "127.0.0.1", hostPort: 58081, containerPort: 80, proto: "tcp")
        #expect(local.text == "127.0.0.1:58081->80/tcp")
        #expect(local.browserURL == URL(string: "http://127.0.0.1:58081"))

        let ipv6 = ContainerDetails.PublishedPort(hostAddress: "::1", hostPort: 8443, containerPort: 443, proto: "tcp")
        #expect(ipv6.browserURL == URL(string: "http://[::1]:8443"))

        let udp = ContainerDetails.PublishedPort(hostAddress: "0.0.0.0", hostPort: 53, containerPort: 53, proto: "udp")
        #expect(udp.browserURL == nil)

        let range = ContainerDetails.PublishedPort(hostAddress: "0.0.0.0", hostPort: 8000, containerPort: 80, proto: "tcp", count: 3)
        #expect(range.text == "8000-8002->80-82/tcp")
        #expect(range.browserURL == URL(string: "http://localhost:8000"))
    }

    @Test("Bind mounts point at their folder on this Mac; volumes don't")
    func mountHostURL() {
        let bind = ContainerDetails.Mount(kind: "bind", source: "/Users/me/site", destination: "/app", options: [])
        #expect(bind.hostURL?.path(percentEncoded: false) == "/Users/me/site/")
        let volume = ContainerDetails.Mount(kind: "volume", source: "data", destination: "/data", options: [])
        #expect(volume.hostURL == nil)
    }

    @Test("Addresses copy without their prefix length")
    func addressWithoutPrefix() {
        #expect(ContainerDetails.addressWithoutPrefix("192.168.66.4/24") == "192.168.66.4")
        #expect(ContainerDetails.addressWithoutPrefix("fd6c::1/64") == "fd6c::1")
        #expect(ContainerDetails.addressWithoutPrefix("192.168.66.1") == "192.168.66.1")
    }

    // MARK: stats.json

    @Test("Maps stats.json: memory/network/blockIO texts, cpuPercent nil")
    func mapStats() throws {
        let stats = try decodeFixture([ContainerResource.ContainerStats].self, named: "stats")
            .map { $0.toContainerStats() }

        #expect(stats.count == 1)

        let s = try #require(stats.first)
        #expect(s.id == "plan-test")

        // cpuUsageUsec is cumulative — the percentage needs two samples (view model)
        #expect(s.cpuPercent == nil)
        #expect(s.cpuUsageUsec == 1631)

        let memText = try #require(s.memoryText)
        #expect(memText.contains("/"))
        #expect(s.memoryLimitBytes == 1_073_741_824)
        #expect(s.networkText != nil)
        #expect(s.blockIOText != nil)
    }

    // MARK: inspect rendering

    @Test("Inspect JSON round-trips the container and keeps slashes unescaped")
    func renderInspect() throws {
        let containers = try decodeFixture([ManagedContainer].self, named: "inspect")
        let json = try renderInspectJSON(containers)

        #expect(json.contains("\"id\" : \"plan-test\""))
        #expect(json.contains("docker.io/library/alpine:latest"))
    }

    // MARK: inspect.json → ContainerDetails

    @Test("Maps inspect.json to the Overview details")
    func mapInspectDetails() throws {
        let container = try #require(try decodeFixture([ManagedContainer].self, named: "inspect").first)
        let d = container.toContainerDetails()

        #expect(d.imageReference == "docker.io/library/alpine:latest")
        #expect(d.imageDigest.hasPrefix("sha256:a2d49ea6"))
        #expect(d.platform.hasPrefix("linux/arm64"))
        #expect(d.runtimeHandler == "container-runtime-linux")

        #expect(d.command == "sleep 600")
        #expect(d.workingDirectory == "/")
        #expect(d.terminal == false)
        #expect(d.environment.first?.key == "PATH")
        #expect(d.environment.first?.value.hasPrefix("/usr/local/sbin") == true)

        #expect(d.cpus == 4)
        #expect(d.memoryBytes == 1_073_741_824)

        let network = try #require(d.networks.first)
        #expect(d.networks.count == 1)
        #expect(network.name == "default")
        #expect(network.hostname == "plan-test")
        #expect(network.ipv4Address == "192.168.64.2/24")
        #expect(network.ipv4Gateway == "192.168.64.1")
        #expect(network.ipv6Address == "fd51:3109:27fb:6012:f80c:ff:fee4:63a1/64")
        #expect(network.macAddress == "fa:0c:00:e4:63:a1")
        #expect(network.mtu == 1280)

        #expect(d.publishedPorts.isEmpty)
        #expect(d.mounts.isEmpty)
        #expect(d.readOnlyRootFilesystem == false)
        #expect(d.rosetta == false)
        #expect(d.capabilitiesAdded.isEmpty)
    }

    @Test("Environment entries split at the first '='")
    func environmentSplitting() {
        let entries = ContainerDetails.keyValues(fromEnvironment: ["A=1", "B=x=y", "C", "D="])
        #expect(entries.map(\.key) == ["A", "B", "C", "D"])
        #expect(entries.map(\.value) == ["1", "x=y", "", ""])
    }
}

// MARK: - Error classification

@Suite("Container API error classification")
struct ContainerAPIErrorTests {

    @Test("XPC connection errors classify as connectionFailed")
    func connectionError() {
        let error = ContainerizationError(.interrupted, message: "XPC connection error: Connection invalid")
        #expect(ContainerAPIRuntime.classify(error) == .connectionFailed)
    }

    @Test("A connection error wrapped as a cause still classifies as connectionFailed")
    func wrappedConnectionError() {
        let error = ContainerizationError(
            .internalError,
            message: "failed to list containers",
            cause: ContainerizationError(.interrupted, message: "XPC connection error: Connection invalid")
        )
        #expect(ContainerAPIRuntime.classify(error) == .connectionFailed)
    }

    @Test("A server-side notFound wrapped by the client classifies as notFound")
    func wrappedNotFound() {
        let error = ContainerizationError(
            .internalError,
            message: "failed to stop container",
            cause: ContainerizationError(.notFound, message: "container ghost not found")
        )
        #expect(
            ContainerAPIRuntime.classify(error)
                == .notFound(message: "failed to stop container: container ghost not found")
        )
    }

    @Test("Other errors classify as failed with the cause chain's messages")
    func genericFailure() {
        let error = ContainerizationError(
            .internalError,
            message: "failed to delete container",
            cause: ContainerizationError(.invalidState, message: "container is running")
        )
        #expect(
            ContainerAPIRuntime.classify(error)
                == .failed(message: "failed to delete container: container is running")
        )
    }
}

// MARK: - Log tailing

@Suite("Container API log tail")
struct ContainerAPILogTailTests {

    private func handle(for text: String) throws -> FileHandle {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "tail-\(UUID().uuidString).log")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return try FileHandle(forReadingFrom: url)
    }

    @Test("Returns the last N non-empty lines")
    func lastLines() throws {
        let fh = try handle(for: "one\ntwo\n\nthree\nfour\n")
        defer { try? fh.close() }
        #expect(try ContainerAPIRuntime.tail(fh, lines: 2) == ["three", "four"])
    }

    @Test("Reads across 1 KB chunk boundaries")
    func acrossChunks() throws {
        let lines = (1...500).map { "line \($0)" }
        let fh = try handle(for: lines.joined(separator: "\n"))
        defer { try? fh.close() }
        #expect(try ContainerAPIRuntime.tail(fh, lines: 300) == Array(lines.suffix(300)))
    }

    @Test("An empty log yields no lines")
    func emptyLog() throws {
        let fh = try handle(for: "")
        defer { try? fh.close() }
        #expect(try ContainerAPIRuntime.tail(fh, lines: 50).isEmpty)
    }
}
