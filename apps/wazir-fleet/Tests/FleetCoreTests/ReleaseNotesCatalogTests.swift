import Foundation
import Testing
@testable import FleetCore

@Suite("Public Release Notes Catalog")
struct ReleaseNotesCatalogTests {
    @Test("Catalog includes all versions from v1.6.0 down to v1.0.0 with highlights")
    func allVersionsPresent() {
        let tags = FleetReleaseNotesCatalog.releases.map(\.tag)
        #expect(tags.contains("v1.6.0"))
        #expect(tags.contains("v1.5.0"))
        #expect(tags.contains("v1.4.0"))
        #expect(tags.contains("v1.3.0"))
        #expect(tags.contains("v1.2.0"))
        #expect(tags.contains("v1.1.0"))
        #expect(tags.contains("v1.0.0"))
        #expect(FleetReleaseNotesCatalog.releases.allSatisfy { !$0.highlights.isEmpty })
    }

    @Test("Public markdown contains no private IPs or local filesystem paths")
    func publicMarkdownIsSafeToShare() {
        let md = FleetReleaseNotesCatalog.fullPublicMarkdown()
        #expect(!md.contains("100."))
        #expect(!md.contains("192.168."))
        #expect(!md.contains("/Users/"))
        #expect(md.contains("Fleet v1.6.0") || md.contains("## v1.6.0"))
    }
}
