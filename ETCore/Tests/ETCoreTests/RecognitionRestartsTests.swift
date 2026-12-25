import Foundation
import Testing
@testable import ETCore

/// Dictation's restarts from Board #196, as VoiceInput meets them.
@Suite struct RecognitionRestartsTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func aBrokenRecognizerStopsAfterAFewTries() {
        var restarts = RecognitionRestarts()
        var now = t0
        var tries = 0
        // Each recognition fails at once with no words.
        while tries < 100 {
            restarts.start(at: now)
            now += 0.05
            tries += 1
            if !restarts.ended(at: now) { break }
        }
        #expect(tries == RecognitionRestarts.limit)
    }

    @Test func pausesInALongDictationKeepListening() {
        var restarts = RecognitionRestarts()
        var now = t0
        for _ in 0..<20 {
            restarts.start(at: now)
            now += 1
            restarts.heard()
            now += 30
            let go = restarts.ended(at: now)
            #expect(go)
        }
    }

    @Test func silenceThatEndsLateKeepsListening() {
        var restarts = RecognitionRestarts()
        var now = t0
        for _ in 0..<10 {
            restarts.start(at: now)
            now += 60
            let go = restarts.ended(at: now)
            #expect(go)
        }
    }

    @Test func wordsBetweenQuickEndsStartTheCountOver() {
        var restarts = RecognitionRestarts()
        var now = t0
        for _ in 0..<(RecognitionRestarts.limit - 1) {
            restarts.start(at: now)
            now += 0.1
            let go = restarts.ended(at: now)
            #expect(go)
        }
        restarts.start(at: now)
        restarts.heard()
        now += 0.5
        let afterWords = restarts.ended(at: now)
        #expect(afterWords)
        #expect(restarts.quickEmptyEnds == 0)
        restarts.start(at: now)
        now += 0.1
        let next = restarts.ended(at: now)
        #expect(next)
    }
}
