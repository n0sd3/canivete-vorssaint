// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum DeluxMouseTests {
    private final class Link: DeluxLink {
        var wired = false
        var clock = 0.0
        var written: [[UInt8]] = []
        /// Writes after which the mouse stays silent.
        var response: [UInt8] = [0x03, 0x30, 0x50, 0, 0]
        var silentAfter = Int.max
        var queued: [[UInt8]] = [[0x03, 0x30, 0x40, 1, 80]]
        func close() {}
        func read(timeout: Double) throws -> [UInt8]? {
            if !queued.isEmpty { return queued.removeFirst() }
            clock += timeout
            return nil
        }
        func write(_ inner: [UInt8]) throws {
            written.append(inner)
            if written.count < silentAfter { queued.append(response) }
        }
    }

    static func run(_ suite: TestSuite) {
        let base = DeluxProfile(name: "Padrão")
        suite.expect(base.problem == nil && DeluxProfile.factory.problem == nil, "delux: built-in profiles are valid")

        let sensor = (try? DeluxPacket.sensor(base)) ?? []
        suite.expect(sensor.count == 56 && sensor[5] == 0x3F && sensor[24] == 3 && sensor[8] == 7
                     && sensor[15] == 0x07 && sensor[23] == 0x02, "delux: sensor packet layout")
        suite.expect((try? DeluxPacket.polling(8000)) == [0x06, 0x09, 0x01, 0x40, 0xBF, 0, 0, 0, 0],
                     "delux: polling packet")
        let light = (try? DeluxPacket.powerLight(base)) ?? []
        suite.expect(Array(light.prefix(11)) == [0x05, 0x0F, 0x01, 0x10, 0x03, 0xA8, 255, 0, 0, 2, 3],
                     "delux: light and power packet")
        let buttons = (try? DeluxPacket.buttons(base.buttons)) ?? []
        suite.expect(buttons.count == 59 && buttons[3] == 0x02 && buttons[18] == 0x18, "delux: button map packet")
        let frame = DeluxPacket.frames([0x06, 0x09])[0]
        suite.expect(frame.count == 64 && Array(frame.prefix(7)) == [0x04, 7, 0, 0x06, 0x09, 0, 26],
                     "delux: receiver frame and checksum")

        let stuck = DeluxMacro(slot: 6, name: "x", steps: [.init(down: true, code: 0x04, delayMs: 10)], mode: .times(1))
        suite.expect((try? DeluxPacket.macro(stuck)) == nil, "delux: a macro may not leave a key down")
        suite.expect(DeluxPacket.snapDelay(20) == 30 && DeluxPacket.snapDelay(39) == 30
                     && DeluxPacket.snapDelay(5000) == 1270, "delux: macro delays are odd tens")

        let ab = DeluxMacro(slot: 7, name: "AB", steps: [
            .init(down: true, code: 4, delayMs: 50), .init(down: false, code: 4, delayMs: 10),
            .init(down: true, code: 5, delayMs: 50), .init(down: false, code: 5, delayMs: 10),
        ], mode: .times(1))
        let expected: [UInt8] = [9, 0x6F, 8, 0, 0, 0, 0, 1, 4, 5, 4, 0x81, 4, 5, 5, 0x81, 5]
            + [UInt8](repeating: 0, count: 92) + [1, 0x23]
        suite.expect((try? DeluxPacket.macro(ab)) == expected, "delux: Rust driver AB macro vector")
        let cable = (try? DeluxPacket.wiredReports(expected)) ?? []
        suite.expect(cable.count == 2 && cable.allSatisfy { $0.count == 64 }
                     && cable[0].prefix(4) == [9, 64, 8, 0] && cable[1].prefix(4) == [9, 64, 8, 1]
                     && Array(cable.flatMap { $0.dropFirst(4) }.prefix(108)) == Array(expected.dropFirst(3)),
                     "delux: cable sends the macro body in two feature reports")
        suite.expect([3, 6, 7].compactMap { DeluxProfile.scriptUsage(slot: $0) } == [0x68, 0x6B, 0x6C],
                     "delux: F13, F16 and F17")
        var follow = base
        follow.lightFollowsDPI = true
        follow.syncLightToStage()
        suite.expect(follow.color == [0, 255, 0] && follow.changedSections(from: base) == [.powerLight],
                     "delux: derived colour alone requires a light write")

        var scripted = base
        scripted.scripts = [.init(slot: 6, label: "", command: "true", previous: .forward)]
        suite.expect(scripted.problem != nil, "delux: a script button must emit its key")
        scripted.buttons[6] = .key(0, 0x6B)
        suite.expect(scripted.problem == nil && scripted.changedSections(from: base) == [.buttons],
                     "delux: binding a script changes only the buttons")

        let probe = Link()
        let connection = DeluxSession(open: { probe }, now: { probe.clock })
        connection.poll()
        connection.close()
        connection.poll()
        _ = connection.apply(base, sections: [.buttons])
        suite.expect(probe.written.isEmpty && connection.status.model == nil, "delux: reconnect needs fresh identification")
        probe.queued = [[3, 0x50, 0x40, 1, 80]]
        connection.poll()
        _ = connection.apply(base, sections: [.buttons])
        suite.expect(probe.written.isEmpty, "delux: unsupported model cannot receive writes")
        probe.queued = [[3, 0x30, 0x40, 1, 80]]
        probe.response = [1, 2, 3]
        if case .failure(.interrupted(let rest)) = connection.apply(base, sections: [.buttons]) {
            suite.expect(rest == [.buttons], "delux: unconfirmed buttons stay pending")
        } else {
            suite.expect(false, "delux: unrelated HID report cannot confirm a write")
        }

        let wired = Link()
        wired.wired = true
        let usb = DeluxSession(open: { wired }, now: { wired.clock })
        usb.poll()
        var fast = base
        fast.polling = 8000
        _ = usb.apply(fast, sections: [.polling])
        suite.expect(wired.written == [[6, 9, 1, 4, 0xFB, 0, 0, 0, 0]], "delux: cable caps polling at 1000 Hz")
        wired.clock += 4
        _ = usb.apply(base, sections: [.buttons])
        suite.expect(usb.status.connection == .awake && wired.written.count == 1, "delux: write window is shorter")

        let link = Link()
        let session = DeluxSession(open: { link }, now: { link.clock })
        session.poll()
        suite.expect(session.status.connection == .awake && session.status.percent == 80, "delux: battery report")
        if case .success = session.apply(base, sections: [.polling, .sensor]) {
            suite.expect(link.written.map { $0[0] } == [0x04, 0x06], "delux: sections go in firmware order")
        } else {
            suite.expect(false, "delux: apply to an awake mouse succeeds")
        }
        link.silentAfter = link.written.count + 2
        link.queued = [[0x03, 0x30, 0x40, 1, 80]]
        let partial = session.apply(base, sections: DeluxSection.allCases)
        if case .failure(let error) = partial {
            suite.expect(error == .interrupted(pending: [.polling, .powerLight, .buttons]),
                         "delux: a mouse that goes quiet leaves the rest pending, got \(error)")
        } else {
            suite.expect(false, "delux: a quiet mouse is reported")
        }
        link.clock += 60
        link.queued = []
        if case .failure(let error) = session.apply(base, sections: [.polling]) {
            suite.expect(error == .asleep, "delux: nothing is sent to a sleeping mouse")
        } else {
            suite.expect(false, "delux: sleeping mouse refuses")
        }
    }
}
