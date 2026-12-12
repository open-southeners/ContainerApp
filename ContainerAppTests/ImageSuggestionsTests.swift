import Foundation
import Testing
@testable import ContainerApp

@Suite("Image suggestions")
struct ImageSuggestionsTests {
    @Test func searchesDockerHubForNames() {
        #expect(ImageSuggestions.lookup(for: "ngi") == .repositories("ngi"))
        #expect(ImageSuggestions.lookup(for: "bitnami/red") == .repositories("bitnami/red"))
        #expect(ImageSuggestions.lookup(for: "docker.io/ngi") == .repositories("ngi"))
    }

    @Test func listsTagsAfterAColon() {
        #expect(ImageSuggestions.lookup(for: "nginx:1.2")
                == .tags(repository: "library/nginx", typed: "nginx", prefix: "1.2"))
        #expect(ImageSuggestions.lookup(for: "bitnami/redis:")
                == .tags(repository: "bitnami/redis", typed: "bitnami/redis", prefix: ""))
        #expect(ImageSuggestions.lookup(for: "docker.io/library/Redis:8")
                == .tags(repository: "library/redis", typed: "docker.io/library/Redis", prefix: "8"))
    }

    @Test func asksNothingForOtherRegistriesDigestsAndShortText() {
        #expect(ImageSuggestions.lookup(for: "ghcr.io/owner/app") == .none)
        #expect(ImageSuggestions.lookup(for: "localhost:5000/app:1") == .none)
        #expect(ImageSuggestions.lookup(for: "localhost/app") == .none)
        #expect(ImageSuggestions.lookup(for: "nginx@sha256:abc") == .none)
        #expect(ImageSuggestions.lookup(for: "n") == .none)
        #expect(ImageSuggestions.lookup(for: "-rm") == .none)
    }

    @Test func localMatchesStartWithThePrefix() {
        let local = ["bitnami/redis:7", "redis:8-alpine", "nginx:latest", "redis:8-alpine"]
        #expect(ImageSuggestions.local(matching: "Redis", in: Array(Set(local)).sorted()).map(\.reference)
                == ["redis:8-alpine", "bitnami/redis:7"])
        #expect(ImageSuggestions.local(matching: "nginx:latest", in: local).isEmpty, "The text itself isn't suggested")
        #expect(ImageSuggestions.local(matching: " ", in: local).isEmpty)
    }

    @Test func localMatchesStartAPartOfTheName() {
        let local = ["alpine:3.23", "axllent/mailpit:v1.29", "imresamu/postgis:18-3.6.1-alpine3.23", "oven/bun:1", "redis:8-alpine"]
        #expect(ImageSuggestions.local(matching: "n", in: local).isEmpty, "A letter inside a name doesn't match")
        #expect(ImageSuggestions.local(matching: "post", in: local).map(\.reference) == ["imresamu/postgis:18-3.6.1-alpine3.23"])
        #expect(ImageSuggestions.local(matching: "alp", in: local).map(\.reference)
                == ["alpine:3.23", "imresamu/postgis:18-3.6.1-alpine3.23", "redis:8-alpine"])
        #expect(ImageSuggestions.local(matching: "bun", in: local).map(\.reference) == ["oven/bun:1"])
    }

    @Test func remoteSuggestionsSkipLocalOnes() {
        let local = [ImageSuggestion(reference: "nginx", source: .local)]
        let remote = [ImageSuggestion(reference: "nginx", source: .dockerHub), ImageSuggestion(reference: "nginx/unit", source: .dockerHub)]
        #expect(ImageSuggestions.merge(local: local, remote: remote).map(\.source) == [.local, .dockerHub])
    }

    @Test func readsDockerHubSearchWithOfficialImagesFirst() throws {
        let json = """
        {"count": 2, "results": [
          {"repo_name": "nginx/nginx-ingress", "short_description": "Ingress", "is_official": false},
          {"repo_name": "nginx", "short_description": "Official build of Nginx.", "is_official": true},
          {"repo_name": "someone/nginx", "short_description": "", "is_official": null}
        ]}
        """
        let suggestions = try ImageSuggestions.repositories(from: Data(json.utf8))
        #expect(suggestions.map(\.reference) == ["nginx", "nginx/nginx-ingress", "someone/nginx"])
        #expect(suggestions[0].isOfficial && suggestions[0].detail == "Official build of Nginx.")
        #expect(suggestions[2].detail == nil)
    }

    @Test func readsTagsAsCompleteReferences() throws {
        let json = #"{"results": [{"name": "1.29.1"}, {"name": "1.29.1-alpine"}]}"#
        #expect(try ImageSuggestions.tags(from: Data(json.utf8), typed: "nginx").map(\.reference)
                == ["nginx:1.29.1", "nginx:1.29.1-alpine"])
    }

    @Test func buildsDockerHubURLs() {
        #expect(ImageSuggestions.url(for: .repositories("ngi"))?.absoluteString
                == "https://hub.docker.com/v2/search/repositories/?query=ngi&page_size=10")
        #expect(ImageSuggestions.url(for: .tags(repository: "library/nginx", typed: "nginx", prefix: "1.2"))?.absoluteString
                == "https://hub.docker.com/v2/namespaces/library/repositories/nginx/tags?page_size=10&ordering=last_updated&name=1.2")
        #expect(ImageSuggestions.url(for: .none) == nil)
    }
}
