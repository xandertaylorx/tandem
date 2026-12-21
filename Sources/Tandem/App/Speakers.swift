import CoreAudio
import Foundation

/// Silences the Mac while the talk key is held, so a video is not heard as part of the request.
@MainActor
enum Speakers {
    private static var silenced: AudioObjectID?
    /// Survives a crash, so the sound can never be left off.
    private static let note = "silencedSpeakers"

    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress) -> UInt32? {
        var a = a, v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(id, &a), AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr else { return nil }
        return v
    }

    private static func mute(_ id: AudioObjectID, _ on: Bool) -> Bool {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), v: UInt32 = on ? 1 : 0, can: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &can) == noErr, can.boolValue else { return false }
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }

    private static var output: AudioObjectID? { read(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice)) }

    /// Wired headphones cannot be heard by the microphone.
    static var audible: Bool {
        guard let id = output else { return false }
        return read(id, address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)) != 0x6864_706E // 'hdpn'
    }

    static func silence() {
        guard silenced == nil, audible, let id = output,
              read(id, address(kAudioDevicePropertyDeviceIsRunningSomewhere)) == 1,
              read(id, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)) == 0, mute(id, true) else { return }
        silenced = id
        UserDefaults.standard.set(true, forKey: note)
    }

    static func restore() {
        guard let id = silenced else { return }
        silenced = nil
        _ = mute(id, false)
        UserDefaults.standard.removeObject(forKey: note)
    }

    /// Called at launch, in case Tandem was closed by force while the key was down.
    static func recover() {
        guard UserDefaults.standard.bool(forKey: note) else { return }
        UserDefaults.standard.removeObject(forKey: note)
        if let id = output { _ = mute(id, false) }
    }
}
