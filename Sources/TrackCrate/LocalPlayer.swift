import AVFAudio
import Foundation
import Combine

@MainActor
final class LocalPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var file: URL?
    @Published private(set) var playing = false
    @Published private(set) var error: String?
    private var native: AVAudioPlayer?
    private var process: Process?

    func toggle(_ url: URL) {
        if file == url {
            if let native {
                if playing { native.pause() }
                else if !native.play() { fail(); return }
            } else if let process, process.isRunning {
                guard playing ? process.suspend() : process.resume() else { fail(); return }
            } else { stop(); return }
            playing.toggle()
            return
        }

        stop()
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            error = "本地文件已移除"
            return
        }
        do {
            // Opening is not enough. macOS 27 opens Ogg Opus but then refuses to play it.
            if let player = try? AVAudioPlayer(contentsOf: url), player.prepareToPlay() {
                player.delegate = self
                native = player
                guard player.play() else { fail(); return }
            } else {
                // Core Audio cannot play this file. Stream it directly from disk,
                // without converting the archive or launching a player window.
                guard let path = Tools().find("ffplay") else {
                    error = "此格式需要 ffplay 才能播放"
                    return
                }
                let task = Process()
                task.executableURL = URL(fileURLWithPath: path)
                task.arguments = ["-nodisp", "-autoexit", "-vn", "-sn", "-nostats", "-loglevel", "error",
                                  "-protocol_whitelist", "file", "-i", url.path]
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = FileHandle.nullDevice
                task.standardError = FileHandle.nullDevice
                task.terminationHandler = { [weak self] finished in
                    Task { @MainActor in
                        guard let self, self.process === finished else { return }
                        if finished.terminationStatus == 0 { self.stop() } else { self.fail() }
                    }
                }
                process = task
                try task.run()
            }
            file = url
            playing = true
        } catch { fail() }
    }

    func stop() {
        native?.stop()
        native = nil
        if let task = process, task.isRunning {
            if !playing { task.resume() }
            task.terminate()
        }
        process = nil
        playing = false
        file = nil
        error = nil
    }

    private func fail() {
        stop()
        error = "无法播放这首歌"
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.native === player else { return }
            if flag { self.stop() } else { self.fail() }
        }
    }
}
