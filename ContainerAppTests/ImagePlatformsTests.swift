import ContainerizationOCI
import Testing
@testable import ContainerApp

@Suite("Image platforms")
struct ImagePlatformsTests {
    let arm64 = Platform(arch: "arm64", os: "linux")
    let arm64v8 = Platform(arch: "arm64", os: "linux", variant: "v8")
    let amd64 = Platform(arch: "amd64", os: "linux")
    let s390x = Platform(arch: "s390x", os: "linux")
    let attestation = Platform(arch: "unknown", os: "unknown")

    @Test func preferredIsThisMacUnlessTheEnvironmentNamesOne() throws {
        #expect(try ImagePlatforms.preferred(environment: [:]) == .current)
        #expect(try ImagePlatforms.preferred(environment: ["CONTAINER_DEFAULT_PLATFORM": "linux/amd64"]) == amd64)
    }

    @Test func pullsOnlyThePreferredPlatform() {
        #expect(ImagePlatforms.pull(available: [amd64, arm64v8, s390x, attestation], preferred: arm64) == arm64)
        #expect(ImagePlatforms.pull(available: nil, preferred: arm64) == arm64)
        #expect(ImagePlatforms.pull(available: [], preferred: arm64) == arm64)
    }

    @Test func pullsTheOnlyPlatformAnImageHas() {
        #expect(ImagePlatforms.pull(available: [amd64, attestation], preferred: arm64) == amd64)
    }

    @Test func pullsEverythingWhenSeveralButNotThePreferredAreOffered() {
        #expect(ImagePlatforms.pull(available: [amd64, s390x], preferred: arm64) == nil)
    }

    @Test func transfersEveryPlatformOnlyWhenAllAreStored() {
        let listed = [amd64, arm64, attestation]
        #expect(ImagePlatforms.transfer(listed: listed, stored: [amd64, arm64], preferred: arm64) == nil)
        #expect(ImagePlatforms.transfer(listed: listed, stored: [arm64], preferred: arm64) == arm64)
        #expect(ImagePlatforms.transfer(listed: listed, stored: [amd64], preferred: arm64) == amd64)
    }
}
