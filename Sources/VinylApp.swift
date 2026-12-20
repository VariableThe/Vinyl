import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var stateActor: AppStateActor!
    private var client: LyricsClient!
    private var bridge: MediaBridge!
    private var menuEngine: MenuBarEngine!
    
    private var pollingTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var notificationFetchTask: Task<Void, Never>?
    private var lyricsFetchTask: Task<Void, Never>?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        stateActor = AppStateActor()
        client = LyricsClient()
        bridge = MediaBridge()
        menuEngine = MenuBarEngine(bridge: bridge)
        
        pollingTask = Task {
            await startPollingLoop()
        }
        
        updateTask = Task {
            await startUpdateLoop()
        }
        
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(playerStateDidChange),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(playerStateDidChange),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )
    }
    
    @objc private func playerStateDidChange(_ notification: Notification) {
        notificationFetchTask?.cancel()
        notificationFetchTask = Task {
            await performFetch()
        }
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        pollingTask?.cancel()
        updateTask?.cancel()
        artworkTask?.cancel()
        notificationFetchTask?.cancel()
        lyricsFetchTask?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
    }
    
    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }
    
    private func performFetch() async {
        let state: PlayerState
        do {
            state = try await bridge.fetchCurrentState()
        } catch {
            print("Polling error: \(error)")
            state = .notRunning
        }
        guard !Task.isCancelled else { return }

        let change = await stateActor.updatePlayback(state: state)
        if case .unchanged = change { return }
        artworkTask?.cancel()
        lyricsFetchTask?.cancel()

        guard case let .trackChanged(track, needsLyrics) = change else { return }
        let newTrackKey = track.trackKey
        print("Now playing: \(track.title) by \(track.artist)")

        artworkTask = Task {
            let artworkData = await bridge.fetchArtwork(for: track.player)
            guard !Task.isCancelled else { return }
            await stateActor.setArtwork(artworkData, forKey: newTrackKey)
        }

        guard needsLyrics else { return }
        lyricsFetchTask = Task {
            var lyricsLines: [LyricLine]? = nil
            var fetchError: Error? = nil

            // 1. Try LRCLIB
            do {
                print("Fetching lrclib lyrics for \(track.title)")
                lyricsLines = try await client.fetchLyrics(
                    track: track.title,
                    artist: track.artist,
                    album: track.album,
                    duration: track.duration
                )
                print("Successfully fetched lrclib lyrics")
            } catch {
                if Task.isCancelled { return }
                print("Failed to fetch lrclib lyrics: \(error)")
                fetchError = error
            }

            guard !Task.isCancelled else { return }

            // 2. Fallback to Apple Music Native Offline
            if lyricsLines == nil && track.player == "Music" {
                if let nativeText = await bridge.fetchAppleMusicLyrics() {
                    print("Fallback: Fetched native lyrics for \(track.title)")
                    lyricsLines = client.parseLyrics(nativeText)
                } else {
                    print("Fallback: No native lyrics found for \(track.title)")
                }
            }

            guard !Task.isCancelled else { return }

            if let finalLyrics = lyricsLines {
                await stateActor.setLyricsLoaded(finalLyrics, forKey: newTrackKey)
            } else if let error = fetchError {
                await stateActor.setLyricsError(error.localizedDescription, forKey: newTrackKey)
            } else {
                await stateActor.setLyricsError("Lyrics not found", forKey: newTrackKey)
            }
        }
    }

    private func startPollingLoop() async {
        while true {
            guard !Task.isCancelled else { break }
            await performFetch()
            
            do {
                var currentInterval = UserDefaults.standard.double(forKey: "pollingInterval")
                if currentInterval < 1.0 { currentInterval = 2.0 } // default if not set
                try await Task.sleep(nanoseconds: UInt64(currentInterval * 1_000_000_000))
            } catch {
                break
            }
        }
    }
    
    private func startUpdateLoop() async {
        while true {
            guard !Task.isCancelled else { break }
            let snapshot = await stateActor.displaySnapshot()
            menuEngine.update(
                state: snapshot.state,
                lyrics: snapshot.lyrics,
                status: snapshot.status,
                artwork: snapshot.artwork.flatMap { NSImage(data: $0) },
                lastUpdated: snapshot.lastUpdated
            )

            do {
                try await Task.sleep(nanoseconds: 100_000_000) // 100ms
            } catch {
                break
            }
        }
    }
}

@main
struct VinylApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
