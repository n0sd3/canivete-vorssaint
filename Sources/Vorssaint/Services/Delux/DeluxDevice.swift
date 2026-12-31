// SPDX-License-Identifier: GPL-3.0-or-later
// IOKit transport and the one thread that owns the mouse.

import Foundation
import IOKit.hid

private final class DeluxHIDLink: DeluxLink {
    let wired: Bool
    private let manager: IOHIDManager
    private let device: IOHIDDevice
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 128)
    private var reports: [[UInt8]] = []
    private var removed = false

    private let cancelled: () -> Bool

    static func open(cancelled: @escaping () -> Bool) -> DeluxHIDLink? {
        // The cable wins when both are there, as in the vendor driver.
        for (product, page, wired) in [(0xFA73, 0x000B, true), (0xFA65, 0xFF00, false)] {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(manager, [
                kIOHIDVendorIDKey: 0x1D57, kIOHIDProductIDKey: product, kIOHIDDeviceUsagePageKey: page,
            ] as CFDictionary)
            guard let device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first,
                  // Shared open: the same device carries the mouse's media keys.
                  IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
            else { continue }
            return DeluxHIDLink(manager: manager, device: device, wired: wired, cancelled: cancelled)
        }
        return nil
    }

    private init(manager: IOHIDManager, device: IOHIDDevice, wired: Bool, cancelled: @escaping () -> Bool) {
        self.cancelled = cancelled
        self.manager = manager
        self.device = device
        self.wired = wired
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 128, { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess, (5...128).contains(length), report[0] == 3 else { return }
            let link = Unmanaged<DeluxHIDLink>.fromOpaque(context).takeUnretainedValue()
            if link.reports.count < 64 { link.reports.append(Array(UnsafeBufferPointer(start: report, count: length))) }
        }, context)
        IOHIDDeviceRegisterRemovalCallback(device, { context, _, _ in
            guard let context else { return }
            Unmanaged<DeluxHIDLink>.fromOpaque(context).takeUnretainedValue().removed = true
        }, context)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    }

    func close() {
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 128, nil, nil)
        IOHIDDeviceRegisterRemovalCallback(device, nil, nil)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    deinit { buffer.deallocate() }

    func read(timeout: Double) throws -> [UInt8]? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if reports.isEmpty { CFRunLoopRunInMode(.defaultMode, max(0, end.timeIntervalSinceNow), true) }
            if removed || cancelled() { throw DeluxError("unplugged") }
            if !reports.isEmpty { return reports.removeFirst() }
        } while end.timeIntervalSinceNow > 0
        return nil
    }

    func write(_ inner: [UInt8]) throws {
        let packets = wired ? try DeluxPacket.wiredReports(inner) : DeluxPacket.frames(inner)
        for packet in packets {
            guard !cancelled() else { throw DeluxError("stopped") }
            let type = wired ? kIOHIDReportTypeFeature : kIOHIDReportTypeOutput
            let status = IOHIDDeviceSetReport(device, type, CFIndex(packet[0]), packet, packet.count)
            guard status == kIOReturnSuccess else { throw DeluxError("HID \(status)") }
            // The vendor driver's pacing.
            if !wired || packets.count > 1 { Thread.sleep(forTimeInterval: 0.2) }
        }
        Thread.sleep(forTimeInterval: 0.5)
    }
}

/// Owns the session on a thread of its own: writes block for seconds.
final class DeluxDevice: @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [(DeluxSession) -> Void] = []
    private var stopped = false

    init(onStatus: @escaping @Sendable (DeluxStatus) -> Void) {
        let thread = Thread { [weak self] in
            let session = DeluxSession(open: { DeluxHIDLink.open { [weak self] in self?.isStopped ?? true } },
                                       now: { ProcessInfo.processInfo.systemUptime })
            var last: DeluxStatus?
            while let self, !self.lock.withLock({ self.stopped }) {
                autoreleasepool {
                    let job = self.lock.withLock { self.jobs.isEmpty ? nil : self.jobs.removeFirst() }
                    if let job { job(session) }
                    if !session.poll() { Thread.sleep(forTimeInterval: 2) }
                    let status = session.status
                    if status != last {
                        last = status
                        onStatus(status)
                    }
                }
            }
            session.close()
        }
        thread.name = "delux-mouse"
        thread.start()
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    func enqueue(_ job: @escaping (DeluxSession) -> Void) {
        lock.withLock { jobs.append(job) }
    }

    func stop() {
        lock.withLock { stopped = true; jobs.removeAll() }
    }
}
