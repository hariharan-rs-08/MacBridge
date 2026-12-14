import AppKit
import ApplicationServices
import CoreAudio
import Foundation

/// S7: what media control can see (read-only).
enum MediaCommand {
    static func run(_ arguments: [String]) {
        // mblab media: what media control can see on this Mac without asking for
        // anything (ADR-017). Prints the default output device, whether it has a
        // software volume and mute, Accessibility trust (media keys) and which
        // media apps are installed and running (Apple Events targets).

        func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                         _ initial: T) -> T? {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
            guard AudioObjectHasProperty(object, &address) else { return nil }
            var value = initial
            var size = UInt32(MemoryLayout<T>.size)
            let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
            return status == noErr ? value : nil
        }

        func settable(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope, element: AudioObjectPropertyElement) -> Bool {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
            guard AudioObjectHasProperty(object, &address) else { return false }
            var isSettable: DarwinBoolean = false
            return AudioObjectIsPropertySettable(object, &address, &isSettable) == noErr && isSettable.boolValue
        }

        let start = Date()
        let device = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
        var name: Unmanaged<CFString>?
        var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        _ = AudioObjectGetPropertyData(device, &nameAddress, 0, nil, &nameSize, &name)
        let transport = property(device, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0
        let out = kAudioDevicePropertyScopeOutput
        let mainVolume = property(device, kAudioDevicePropertyVolumeScalar, scope: out, element: kAudioObjectPropertyElementMain, Float32(0))
        let channel1Volume = property(device, kAudioDevicePropertyVolumeScalar, scope: out, element: 1, Float32(0))
        let mute = property(device, kAudioDevicePropertyMute, scope: out, element: kAudioObjectPropertyElementMain, UInt32(0))
        let volumeSettable = settable(device, kAudioDevicePropertyVolumeScalar, scope: out, element: kAudioObjectPropertyElementMain)
            || settable(device, kAudioDevicePropertyVolumeScalar, scope: out, element: 1)
        let muteSettable = settable(device, kAudioDevicePropertyMute, scope: out, element: kAudioObjectPropertyElementMain)
        let ms = Date().timeIntervalSince(start) * 1000

        func fourCC(_ value: UInt32) -> String {
            String(bytes: [24, 16, 8, 0].map { UInt8((value >> $0) & 0xFF) }, encoding: .ascii) ?? "\(value)"
        }

        print("Default output: \(name?.takeRetainedValue() as String? ?? "?") (transport \(fourCC(transport)))")
        print("Volume (main): \(mainVolume.map { String(format: "%.2f", $0) } ?? "none"), channel 1: \(channel1Volume.map { String(format: "%.2f", $0) } ?? "none"), settable: \(volumeSettable)")
        print("Mute: \(mute.map { $0 != 0 ? "on" : "off" } ?? "none"), settable: \(muteSettable)")
        print(String(format: "CoreAudio reads: %.2f ms", ms))
        print("Accessibility trusted (media keys): \(AXIsProcessTrusted())")
        for bundleID in ["com.apple.Music", "com.spotify.client"] {
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
            print("\(bundleID): installed \(installed), running \(running)")
        }
        print("shortcuts CLI: \(FileManager.default.isExecutableFile(atPath: "/usr/bin/shortcuts"))")
    }
}
