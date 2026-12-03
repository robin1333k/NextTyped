import Foundation
import Testing

@Suite struct OwnProcessAXHopTests {
    @Test func ownProcessReadRunsOnTheMainThread() async {
        let onMain = await Task.detached {
            await OwnProcessAXHop.run(ownProcess: true) { Thread.isMainThread }
        }.value
        #expect(onMain)
    }

    @Test func otherAppReadStaysOffTheMainThread() async {
        let onMain = await Task.detached {
            await OwnProcessAXHop.run(ownProcess: false) { Thread.isMainThread }
        }.value
        #expect(!onMain)
    }
}
