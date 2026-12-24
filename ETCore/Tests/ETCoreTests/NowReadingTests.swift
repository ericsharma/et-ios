import Testing
@testable import ETCore

/// The orders from Board #181, as Speaker meets them.
@Suite struct NowReadingTests {
    /// Stands for an AVSpeechUtterance or an AVAudioPlayer.
    final class Reading {}

    @Test func naturalVoiceStartsWhileThePhoneVoiceReads() {
        var now = NowReading()
        let phoneVoice = Reading()
        now.start(ObjectIdentifier(phoneVoice))
        // play(): stop() stops the utterance, whose end comes later; the
        // player starts first.
        let naturalVoice = Reading()
        now.start(ObjectIdentifier(naturalVoice))
        // The late end must not clear the player.
        #expect(!now.isCurrent(ObjectIdentifier(phoneVoice)))
        #expect(now.isCurrent(ObjectIdentifier(naturalVoice)))
    }

    @Test func aNewReplyWhileThePhoneVoiceReads() {
        var now = NowReading()
        let first = Reading()
        now.start(ObjectIdentifier(first))
        let second = Reading()
        now.start(ObjectIdentifier(second))
        #expect(!now.isCurrent(ObjectIdentifier(first)))
        #expect(now.isCurrent(ObjectIdentifier(second)))
    }

    @Test func stopWaitsForTheEndOfTheUtterance() {
        var now = NowReading()
        let phoneVoice = Reading()
        now.start(ObjectIdentifier(phoneVoice))
        // Stop: nothing new starts, so its end, when it comes, ends
        // read-aloud and closes the audio session.
        #expect(now.isCurrent(ObjectIdentifier(phoneVoice)))
        now.stop()
        #expect(now.current == nil)
    }

    @Test func anEndAfterTheStopChangesNothing() {
        var now = NowReading()
        let player = Reading()
        now.start(ObjectIdentifier(player))
        now.stop()
        #expect(!now.isCurrent(ObjectIdentifier(player)))
    }
}
