import Testing

@testable import StickyKit

@Test func specVersionIsQuotedStringForm() {
    #expect(StickyKit.specVersion == "0.2")
}
