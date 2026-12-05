import CoreFoundation
import Foundation
import IOKit
import IOKit.hid
import Observation

@_silgen_name("IOHIDEventSystemClientCreateWithType")
private func _hidClientCreate(_ allocator: CFAllocator?, _ type: Int32, _ attrs: CFDictionary?) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func _hidClientCopyServices(_ client: CFTypeRef) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDEventSystemClientCopyProperty")
private func _hidClientCopyProperty(_ client: CFTypeRef, _ key: CFString) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventSystemClientSetProperty")
private func _hidClientSetProperty(_ client: CFTypeRef, _ key: CFString, _ value: CFTypeRef) -> Bool
@_silgen_name("IOHIDServiceClientConformsTo")
private func _hidServiceConformsTo(_ service: CFTypeRef, _ usagePage: UInt32, _ usage: UInt32) -> Bool
@_silgen_name("IOHIDServiceClientCopyProperty")
private func _hidServiceCopyProperty(_ service: CFTypeRef, _ key: CFString) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDServiceClientSetProperty")
private func _hidServiceSetProperty(_ service: CFTypeRef, _ key: CFString, _ value: CFTypeRef) -> Bool

struct KeyMapping: Equatable, Hashable, Sendable {
    let src: UInt64
    let dst: UInt64

    static let capsLock: UInt64 = 0x7_0000_0039
    static let noAction: UInt64 = 0x0
    static let disableCapsLock = KeyMapping(src: capsLock, dst: noAction)

    static func applyingCapsLockDisable(to existing: [KeyMapping]) -> (updated: [KeyMapping], previous: KeyMapping?) {
        let previous = existing.first { $0.src == capsLock && $0.dst != noAction }
        let updated = existing.filter { $0.src != capsLock } + [.disableCapsLock]
        return (updated, previous)
    }

    static func restoringCapsLock(in current: [KeyMapping], previous: KeyMapping?) -> [KeyMapping] {
        var restored = current.filter { $0 != .disableCapsLock }
        if let previous, !restored.contains(where: { $0.src == capsLock }) {
            restored.append(previous)
        }
        return restored
    }
}

@MainActor
@Observable
final class FnLockController {
    static let fnStateDidChangeNotification = Notification.Name("com.apple.keyboard.fnstatedidchange")

    private static let fnKeyModeKey = "HIDFKeyMode"
    private static let capsLockLEDKey = "HIDCapsLockLED"
    private static let userKeyMappingKey = "UserKeyMapping"
    private static let mappingSrcKey = "HIDKeyboardModifierMappingSrc"
    private static let mappingDstKey = "HIDKeyboardModifierMappingDst"
    private static let fnStatePrefKey = "com.apple.keyboard.fnState"

    private(set) var isFnLocked = false
    private(set) var hasInputMonitoring = false
    private(set) var isActive = false

    @ObservationIgnored private let hidClient: CFTypeRef?
    @ObservationIgnored private var hidManager: IOHIDManager?
    @ObservationIgnored private var capsLockIsDown = false
    @ObservationIgnored private var previousCapsLockMapping: KeyMapping?
    @ObservationIgnored private var didApplyKeyMapping = false
    @ObservationIgnored private var isShutDown = false

    init() {
        self.hidClient = _hidClientCreate(kCFAllocatorDefault, 2, nil)?.takeRetainedValue()
            ?? _hidClientCreate(kCFAllocatorDefault, 1, nil)?.takeRetainedValue()
        self.isFnLocked = readFnLocked()
        self.hasInputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    func start() {
        guard !isShutDown else { return }
        isFnLocked = readFnLocked()
        hasInputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        guard hasInputMonitoring, !isActive else { return }
        guard startHIDManager() else { return }

        isActive = true
        clearCapsLockModifierState()
        applyCapsLockDisableMapping()
        setCapsLockLED(isFnLocked ? "On" : "Off")
    }

    @discardableResult
    func requestInputMonitoring() -> Bool {
        let granted = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        hasInputMonitoring = granted || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        if hasInputMonitoring { start() }
        return hasInputMonitoring
    }

    func setFnLocked(_ locked: Bool) {
        isFnLocked = locked
        writeFnLocked(locked, persistPreference: true)
        if isActive { setCapsLockLED(locked ? "On" : "Off") }
    }

    func syncFromSystem() {
        isFnLocked = readFnLocked()
        if isActive { setCapsLockLED(isFnLocked ? "On" : "Off") }
    }

    func handleSystemWake() {
        guard !isShutDown else { return }
        isFnLocked = readFnLocked()
        if isActive { reapplyHardwareState() }
    }

    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        capsLockIsDown = false
        stopHIDManager()

        if isActive {
            setCapsLockLED("Auto")
            isActive = false
        }
        if didApplyKeyMapping {
            let restored = KeyMapping.restoringCapsLock(in: readUserKeyMappings(), previous: previousCapsLockMapping)
            _ = writeUserKeyMappings(restored)
            didApplyKeyMapping = false
            previousCapsLockMapping = nil
        }
    }

    // MARK: - Private HID helpers

    private func keyboardServices() -> [CFTypeRef] {
        guard let hidClient, let raw = _hidClientCopyServices(hidClient)?.takeRetainedValue() else { return [] }
        return (raw as [AnyObject]).filter {
            _hidServiceConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard))
        }
    }

    private func readFnLocked() -> Bool {
        if let hidClient {
            if let num = _hidClientCopyProperty(hidClient, Self.fnKeyModeKey as CFString)?.takeRetainedValue() as? NSNumber {
                return num.int32Value != 0
            }
            for service in keyboardServices() {
                if let num = _hidServiceCopyProperty(service, Self.fnKeyModeKey as CFString)?.takeRetainedValue() as? NSNumber {
                    return num.int32Value != 0
                }
            }
        }
        return (CFPreferencesCopyValue(
            Self.fnStatePrefKey as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? Bool) ?? false
    }

    private func writeFnLocked(_ locked: Bool, persistPreference: Bool) {
        let number = NSNumber(value: locked ? Int32(1) : Int32(0))
        if let hidClient {
            _ = _hidClientSetProperty(hidClient, Self.fnKeyModeKey as CFString, number)
            for service in keyboardServices() {
                _ = _hidServiceSetProperty(service, Self.fnKeyModeKey as CFString, number)
            }
        }
        guard persistPreference else { return }
        CFPreferencesSetValue(
            Self.fnStatePrefKey as CFString,
            locked ? kCFBooleanTrue : kCFBooleanFalse,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        DistributedNotificationCenter.default().postNotificationName(
            Self.fnStateDidChangeNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func setCapsLockLED(_ mode: String) {
        let value = mode as CFString
        for service in keyboardServices() {
            _ = _hidServiceSetProperty(service, Self.capsLockLEDKey as CFString, value)
        }
    }

    private func clearCapsLockModifierState() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != MACH_PORT_NULL else { return }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == kIOReturnSuccess else { return }
        defer { IOServiceClose(connect) }
        var isOn = false
        if IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &isOn) == kIOReturnSuccess, isOn {
            _ = IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), false)
        }
    }

    private func readUserKeyMappings() -> [KeyMapping] {
        guard let hidClient else { return [] }
        let raw = keyboardServices().compactMap {
            _hidServiceCopyProperty($0, Self.userKeyMappingKey as CFString)?.takeRetainedValue() as? [[String: Any]]
        }.first { !$0.isEmpty }
            ?? (_hidClientCopyProperty(hidClient, Self.userKeyMappingKey as CFString)?.takeRetainedValue() as? [[String: Any]])
            ?? []
        return raw.compactMap { dict in
            guard let src = (dict[Self.mappingSrcKey] as? NSNumber)?.uint64Value,
                  let dst = (dict[Self.mappingDstKey] as? NSNumber)?.uint64Value
            else { return nil }
            return KeyMapping(src: src, dst: dst)
        }
    }

    private func writeUserKeyMappings(_ mappings: [KeyMapping]) -> Bool {
        guard let hidClient else { return false }
        let array = mappings.map {
            [Self.mappingSrcKey: NSNumber(value: $0.src), Self.mappingDstKey: NSNumber(value: $0.dst)]
        } as CFArray
        var ok = _hidClientSetProperty(hidClient, Self.userKeyMappingKey as CFString, array)
        for service in keyboardServices() {
            ok = _hidServiceSetProperty(service, Self.userKeyMappingKey as CFString, array) || ok
        }
        return ok
    }

    private func applyCapsLockDisableMapping() {
        let (updated, previous) = KeyMapping.applyingCapsLockDisable(to: readUserKeyMappings())
        if !didApplyKeyMapping { previousCapsLockMapping = previous }
        if writeUserKeyMappings(updated) { didApplyKeyMapping = true }
    }

    private func reapplyHardwareState() {
        guard isActive, !isShutDown else { return }
        applyCapsLockDisableMapping()
        writeFnLocked(isFnLocked, persistPreference: false)
        setCapsLockLED(isFnLocked ? "On" : "Off")
    }

    private func startHIDManager() -> Bool {
        stopHIDManager()
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let element = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(element) == UInt32(kHIDPage_KeyboardOrKeypad),
                  IOHIDElementGetUsage(element) == UInt32(kHIDUsage_KeyboardCapsLock)
            else { return }
            let isPressed = IOHIDValueGetIntegerValue(value) != 0
            let addr = UInt(bitPattern: context)
            MainActor.assumeIsolated {
                guard let ptr = UnsafeMutableRawPointer(bitPattern: addr) else { return }
                let ctrl = Unmanaged<FnLockController>.fromOpaque(ptr).takeUnretainedValue()
                if isPressed {
                    guard !ctrl.capsLockIsDown else { return }
                    ctrl.capsLockIsDown = true
                    ctrl.setFnLocked(!ctrl.isFnLocked)
                } else {
                    ctrl.capsLockIsDown = false
                }
            }
        }, context)

        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, _ in
            guard let context else { return }
            let addr = UInt(bitPattern: context)
            MainActor.assumeIsolated {
                guard let ptr = UnsafeMutableRawPointer(bitPattern: addr) else { return }
                Unmanaged<FnLockController>.fromOpaque(ptr).takeUnretainedValue().reapplyHardwareState()
            }
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return false
        }
        hidManager = manager
        return true
    }

    private func stopHIDManager() {
        guard let manager = hidManager else { return }
        IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        hidManager = nil
    }
}
