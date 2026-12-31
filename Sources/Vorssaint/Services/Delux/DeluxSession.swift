// SPDX-License-Identifier: GPL-3.0-or-later
// What the mouse reports, and the gates every write goes through. The
// transport and the clock are injected; one thread owns a session.

import Foundation

protocol DeluxLink: AnyObject {
    var wired: Bool { get }
    func close()
    /// Next input report, waiting up to `timeout` seconds. Throws once unplugged.
    func read(timeout: Double) throws -> [UInt8]?
    /// One command (inner packet), framed and paced for the transport.
    func write(_ inner: [UInt8]) throws
}

struct DeluxStatus: Equatable {
    enum Connection { case absent, asleep, awake }
    var connection = Connection.absent
    var model: UInt8?
    var battery: DeluxBattery?
    var percent: Int?
    var stage: Int?
    var polling: Int?
    var light: Int?
    var wired = false
}

enum DeluxApplyError: Error, Equatable {
    case absent, asleep, unsupported(UInt8), invalid(String)
    /// Stopped partway: `pending` did not reach the mouse.
    case interrupted(pending: [DeluxSection])
}

final class DeluxSession {
    static let model: UInt8 = 0x30
    static let awakeWindow = 6.0
    static let writeWindow = 3.0
    static let batterySettle = 10.0

    private let open: () -> DeluxLink?
    private let now: () -> Double
    private var link: DeluxLink?
    private var lastHeard: Double?
    private var settleUntil = 0.0
    private var seen = DeluxStatus()

    init(open: @escaping () -> DeluxLink?, now: @escaping () -> Double) {
        self.open = open
        self.now = now
    }

    var status: DeluxStatus {
        var s = seen
        if let link {
            s.wired = link.wired
            s.connection = heard(within: Self.awakeWindow) ? .awake : .asleep
        } else {
            s.connection = .absent
        }
        return s
    }

    /// (Re)open if needed and read one report. False when there is no mouse.
    @discardableResult
    func poll(timeout: Double = 0.1) -> Bool {
        if link == nil { link = open() }
        guard let link else { return false }
        do {
            if let report = try link.read(timeout: timeout) { record(report) }
            return true
        } catch {
            close()
            return false
        }
    }

    func close() {
        link?.close()
        link = nil
        lastHeard = nil
        settleUntil = 0
        seen = DeluxStatus()
    }

    private func heard(within window: Double) -> Bool {
        lastHeard.map { now() - $0 <= window } ?? false
    }

    private func record(_ report: [UInt8]) {
        guard let (model, event) = DeluxEvent.parse(report) else { return }
        let time = now()
        lastHeard = time
        seen.model = model
        switch event {
        case .battery(let state, let percent):
            // The reading jumps around right after the charger is unplugged.
            if state == .discharging, seen.battery == .charging || seen.battery == .full {
                settleUntil = time + Self.batterySettle
            }
            if !(state == .discharging && time < settleUntil && seen.percent != nil) { seen.percent = percent }
            seen.battery = state
        case .stage(let stage): seen.stage = stage
        case .polling(let rate): if let rate { seen.polling = rate }
        case .light(let mode): seen.light = mode
        case .other: break
        }
    }

    /// Send the given sections of `profile`, in firmware order.
    func apply(_ profile: DeluxProfile, sections: [DeluxSection]) -> Result<Void, DeluxApplyError> {
        if let problem = profile.problem { return .failure(.invalid(problem)) }
        let wanted = DeluxSection.allCases.filter(sections.contains)
        var packets: [(DeluxSection, [UInt8])] = []
        do {
            for section in wanted {
                switch section {
                case .sensor: packets.append((section, try DeluxPacket.sensor(profile)))
                // The cable is full-speed USB: never more than 1000 Hz over it.
                case .polling:
                    let rate = link?.wired == true ? min(profile.polling, 1000) : profile.polling
                    packets.append((section, try DeluxPacket.polling(rate)))
                case .powerLight: packets.append((section, try DeluxPacket.powerLight(profile)))
                case .buttons: packets.append((section, try DeluxPacket.buttons(profile.buttons)))
                case .macros:
                    for macro in profile.macros.sorted(by: { $0.slot < $1.slot }) {
                        packets.append((section, try DeluxPacket.macro(macro)))
                    }
                }
            }
        } catch {
            return .failure(.invalid((error as? DeluxError)?.message ?? "\(error)"))
        }
        let (sent, error) = send(packets.map(\.1))
        // What reached the mouse is now its state.
        let pending = DeluxSection.allCases.filter { s in packets.dropFirst(sent).contains { $0.0 == s } }
        for section in wanted where link != nil && !pending.contains(section) {
            switch section {
            case .sensor: seen.stage = profile.currentStage
            case .polling: seen.polling = profile.polling
            case .powerLight: seen.light = profile.lightMode
            case .buttons, .macros: break
            }
        }
        guard let error else { return .success(()) }
        return .failure(sent == 0 && error != .interrupted(pending: []) ? error : .interrupted(pending: pending))
    }

    /// The reset command changes nothing by itself (seen on hardware), so it is
    /// followed by every section of the factory profile.
    func factoryReset() -> Result<Void, DeluxApplyError> {
        if let error = send([DeluxPacket.factoryReset]).1 {
            return .failure(error == .interrupted(pending: []) ? .interrupted(pending: DeluxSection.allCases) : error)
        }
        return apply(.factory, sections: DeluxSection.allCases)
    }

    /// Returns how many packets are known to have reached an awake mouse.
    private func send(_ packets: [[UInt8]]) -> (Int, DeluxApplyError?) {
        for (done, inner) in packets.enumerated() {
            guard let link else { return (done, .absent) }
            do {
                while let report = try link.read(timeout: 0) { record(report) }
                guard heard(within: Self.writeWindow), let model = seen.model else { return (done, .asleep) }
                guard model == Self.model else { return (done, .unsupported(model)) }
                try link.write(inner)
                // No ack exists: the next report is the only evidence that
                // the mouse was still listening.
                var confirmed = false
                for _ in 0..<12 where !confirmed {
                    if let report = try link.read(timeout: 0.25), let event = DeluxEvent.parse(report) {
                        record(report)
                        guard event.model == Self.model else { return (done, .interrupted(pending: [])) }
                        confirmed = true
                    }
                }
                guard confirmed else { return (done, .interrupted(pending: [])) }
            } catch {
                close()
                return (done, .interrupted(pending: []))
            }
        }
        return (packets.count, nil)
    }
}
