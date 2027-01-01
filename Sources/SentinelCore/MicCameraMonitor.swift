import CoreAudio
import Foundation

/// Detects when the microphone is actively in use system-wide, via CoreAudio's
/// "is running somewhere" flag on the default input device. This works
/// without Full Disk Access or any special entitlement — it's a public,
/// documented property any app can read. The tradeoff: it tells you mic/camera
/// usage STARTED, not reliably which process started it (that attribution
/// needs exec-level visibility — the same eslogger/FDA path already deferred
/// to the VM). This monitor pairs the timing with whatever app is frontmost
/// as its best-effort guess.
public final class MicCameraMonitor {
    public var onMicActive: ((Bool) -> Void)?

    private var deviceID = AudioDeviceID(kAudioObjectUnknown)
    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private var runningAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    public init() {}

    public func start() {
        var deviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &deviceAddress, 0, nil, &size, &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return }

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.checkMicState()
        }
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(deviceID, &runningAddress, DispatchQueue.main, block)
        checkMicState()
    }

    public func stop() {
        guard let block = listenerBlock, deviceID != kAudioObjectUnknown else { return }
        AudioObjectRemovePropertyListenerBlock(deviceID, &runningAddress, DispatchQueue.main, block)
        listenerBlock = nil
    }

    private func checkMicState() {
        var isRunning: UInt32 = 0
        var runningSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &runningAddress, 0, nil, &runningSize, &isRunning)
        guard status == noErr else { return }
        onMicActive?(isRunning != 0)
    }
}
