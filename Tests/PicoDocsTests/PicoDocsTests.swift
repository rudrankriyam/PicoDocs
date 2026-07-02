import Foundation
import Testing
import UniformTypeIdentifiers
@testable import PicoDocs

@Suite("PicoDocument correctness")
@MainActor
struct PicoDocumentTests {
    @Test func equalDocumentsCanBeFoundInASet() {
        let url = URL(fileURLWithPath: "/tmp/report.txt")
        let lhs = PicoDocument(url: url, utType: .plainText)
        let rhs = PicoDocument(url: url, utType: .plainText)

        #expect(lhs == rhs)
        #expect(lhs.hashValue == rhs.hashValue)
        #expect(Set([lhs]).contains(rhs))
    }

    @Test func parentChildDocumentsReleaseTogether() {
        weak var releasedParent: PicoDocument?
        weak var releasedChild: PicoDocument?

        do {
            let parent = PicoDocument(url: URL(fileURLWithPath: "/tmp/folder"), utType: .folder)
            let child = PicoDocument(url: URL(fileURLWithPath: "/tmp/folder/report.txt"), utType: .plainText, parent: parent)

            releasedParent = parent
            releasedChild = child

            #expect(child.parent === parent)
            #expect(parent.children?.first === child)
        }

        #expect(releasedParent == nil)
        #expect(releasedChild == nil)
    }
}
