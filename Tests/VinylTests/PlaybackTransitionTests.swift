import Foundation
import Testing
@testable import Vinyl

struct PlaybackTransitionTests {
    private let track = Track(title: "First", artist: "Artist", album: "Album", duration: 120, player: "Music")
    private let next = Track(title: "Next", artist: "Artist", album: "Album", duration: 150, player: "Spotify")
    private let lines = [LyricLine(timestamp: 0, text: "First lyrics")]

    private func makeActor() -> AppStateActor {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("lyrics_cache.json")
        return AppStateActor(cacheFileURL: cacheURL)
    }

    @Test(arguments: [PlayerState.stopped, .notRunning])
    func endingPlaybackClearsDisplayedLyricsButKeepsCache(_ endState: PlayerState) async {
        let actor = makeActor()
        await actor.updatePlayback(state: .playing(track: track, position: 0))
        await actor.setLyricsLoaded(lines, forKey: track.trackKey)

        await actor.updatePlayback(state: endState)
        let displayed = await actor.getLyrics()
        #expect(displayed.status == .none)
        #expect(displayed.lyrics.isEmpty)
        let cached = await actor.getCachedLyrics(forKey: track.trackKey)
        #expect(cached?.map(\.text) == ["First lyrics"])
    }

    @Test
    func changingTracksDropsPreviousLyricsBeforeTheNextResponse() async {
        let actor = makeActor()
        await actor.updatePlayback(state: .playing(track: track, position: 0))
        await actor.setLyricsLoaded(lines, forKey: track.trackKey)

        await actor.updatePlayback(state: .paused(track: next, position: 1))
        let displayed = await actor.getLyrics()
        #expect(displayed.lyrics.isEmpty)
        #expect(displayed.status == .loading)
    }

    @Test
    func pausingAndResumingTheSameTrackKeepsLyrics() async {
        let actor = makeActor()
        await actor.updatePlayback(state: .playing(track: track, position: 0))
        await actor.setLyricsLoaded(lines, forKey: track.trackKey)

        await actor.updatePlayback(state: .paused(track: track, position: 15))
        await actor.updatePlayback(state: .playing(track: track, position: 15))
        let displayed = await actor.getLyrics()
        #expect(displayed.status == .loaded)
        #expect(displayed.lyrics.map(\.text) == ["First lyrics"])
    }

    @Test
    func returnAfterPlayerExitRestoresLyricsAndRequestsFreshArtwork() async {
        let actor = makeActor()
        let playing = PlayerState.playing(track: track, position: 0)
        await actor.updatePlayback(state: playing)
        await actor.setLyricsLoaded(lines, forKey: track.trackKey)
        await actor.setArtwork(Data([1]), forKey: track.trackKey)
        await actor.updatePlayback(state: .notRunning)
        await actor.setArtwork(Data([2]), forKey: track.trackKey)
        let inactive = await actor.displaySnapshot()
        #expect(inactive.artwork == nil)

        let change = await actor.updatePlayback(state: playing)
        #expect(change == .trackChanged(track, needsLyrics: false))
        let restored = await actor.displaySnapshot()
        #expect(restored.state == playing)
        #expect(restored.status == .loaded)
        #expect(restored.lyrics.map(\.text) == ["First lyrics"])
        #expect(restored.artwork == nil)
    }

    @Test
    func anEmptyCacheEntryStillRequestsLyrics() async {
        let actor = makeActor()
        let playing = PlayerState.playing(track: track, position: 0)
        await actor.updatePlayback(state: playing)
        await actor.setLyricsLoaded([], forKey: track.trackKey)
        await actor.updatePlayback(state: .stopped)

        let change = await actor.updatePlayback(state: playing)
        #expect(change == .trackChanged(track, needsLyrics: true))
        let loading = await actor.displaySnapshot()
        #expect(loading.status == .loading)
    }

    @Test
    func lateArtworkCannotReplaceTheNewCover() async {
        let actor = makeActor()
        await actor.updatePlayback(state: .playing(track: track, position: 0))
        await actor.setArtwork(Data([1]), forKey: track.trackKey)
        await actor.updatePlayback(state: .playing(track: next, position: 0))
        let loading = await actor.displaySnapshot()
        #expect(loading.artwork == nil)

        await actor.setArtwork(Data([2]), forKey: next.trackKey)
        let change = await actor.updatePlayback(state: .paused(track: next, position: 5))
        #expect(change == .unchanged)
        await actor.setArtwork(Data([1]), forKey: track.trackKey)
        let paused = await actor.displaySnapshot()
        #expect(paused.state == .paused(track: next, position: 5))
        #expect(paused.artwork == Data([2]))
    }
}
