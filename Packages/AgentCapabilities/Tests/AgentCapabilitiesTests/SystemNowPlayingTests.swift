import Foundation
import Testing
@testable import AgentCapabilities

@Suite("System Now Playing (ADR-017)")
struct SystemNowPlayingTests {
    private func parse(_ line: String) -> (song: NowPlaying?, failure: String?) {
        SystemNowPlaying.parse(Data(line.utf8)) { $0 == 42 ? "com.google.Chrome" : nil }
    }

    @Test func aVideoInABrowserIsTheSong() {
        let result = parse(#"{"title":"Shararat","artist":"Saregama Music","album":"","playing":true,"pid":42}"# + "\n")
        #expect(result.failure == nil)
        #expect(result.song == NowPlaying(title: "Shararat", artist: "Saregama Music", app: "com.google.Chrome", playing: true))
    }

    @Test func nothingPlayingIsNoSongAndNoFailure() {
        let result = parse(#"{"title":"","artist":"","playing":false,"pid":0}"#)
        #expect(result.song == nil && result.failure == nil, "the reader works; Music and Spotify aren't asked")
    }

    @Test func theAlbumStandsInForAMissingArtist() {
        #expect(parse(#"{"title":"Episode 4","artist":"","album":"A Podcast","playing":false,"pid":7}"#).song?.artist == "A Podcast")
    }

    @Test func errorsAndGarbageAreFailures() {
        #expect(parse(#"{"error":"MediaRemote didn't answer"}"#).failure == "MediaRemote didn't answer")
        #expect(parse("perl: something odd").failure != nil)
        #expect(parse("").failure != nil)
    }

    @Test func longTitlesAreCut() {
        let long = String(repeating: "a", count: 300)
        #expect(parse(#"{"title":"\#(long)","playing":true}"#).song?.title.count == 120)
    }

    @Test func outsideTheAppThereIsNoReader() {
        #expect(SystemNowPlaying.bundled(Bundle(for: Marker.self)) == nil)
    }
    private final class Marker {}
}
