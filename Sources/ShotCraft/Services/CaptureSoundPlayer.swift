import AppKit
import Foundation

@MainActor
enum CaptureSoundPlayer {
    static let defaultVolume: Float = 0.25

    private static let candidatePaths: [String] = [
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif"
    ]

    private static var cachedSound: NSSound?

    static func play(volume: Float = defaultVolume) {
        let sound: NSSound?
        if let cached = cachedSound {
            sound = cached
        } else {
            let loaded = loadSound()
            cachedSound = loaded
            sound = loaded
        }

        guard let sound else { return }
        if sound.isPlaying {
            sound.stop()
        }
        sound.volume = min(max(volume, 0.0), 1.0)
        sound.play()
    }

    private static func loadSound() -> NSSound? {
        for path in candidatePaths where FileManager.default.fileExists(atPath: path) {
            if let sound = NSSound(contentsOfFile: path, byReference: true) {
                return sound
            }
        }
        return NSSound(named: NSSound.Name("Tink"))
    }
}
