import Foundation
import Testing

@testable import ParleyDomain

/// Only web pages (and, for cards, contact links) are links the app hands to an opener.
struct WebURLTests {
    @Test func httpAndHTTPSOnly() {
        #expect(URL(string: "https://example.com/a")!.isWebURL)
        #expect(URL(string: "http://example.com/a")!.isWebURL)
        #expect(URL(string: "HTTPS://example.com/a")!.isWebURL)
        #expect(!URL(string: "file:///etc/passwd")!.isWebURL)
        #expect(!URL(string: "smb://server/share")!.isWebURL)
        #expect(!URL(string: "mailto:someone@example.com")!.isWebURL)
        #expect(!URL(string: "tel:+15551234")!.isWebURL)
    }
    @Test func cardsMayAlsoOpenContactLinks() {
        #expect(URL(string: "mailto:someone@example.com")!.isWebOrContactURL)
        #expect(URL(string: "tel:+15551234")!.isWebOrContactURL)
        #expect(URL(string: "https://example.com/a")!.isWebOrContactURL)
        #expect(!URL(string: "file:///etc/passwd")!.isWebOrContactURL)
        #expect(!URL(string: "smb://server/share")!.isWebOrContactURL)
    }
}
