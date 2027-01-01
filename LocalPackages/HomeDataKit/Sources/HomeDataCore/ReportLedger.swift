import Foundation

/// What the agent last reported about each device, so that it reports a
/// device only when something changed (SPEC.md, "What is reported").
///
/// In memory only: after a restart every device is reported once more.
public struct ReportLedger: Sendable {
    private struct Entry: Sendable {
        var device: Device
        var at: Date
    }

    private var reported: [String: Entry] = [:]
    /// The home, owners, readers and location the entries were reported with.
    private var envelope: Snapshot?

    public init() {}

    /// The report to send for `report`'s one device, each changed reading
    /// carrying its `previous` value; `nil` when nothing changed since its
    /// last report.
    public mutating func changed(_ report: Snapshot) -> Snapshot? {
        startOverIfNew(report)
        guard let current = report.devices.first else { return nil }
        let last = reported[current.deviceID]?.device
        var device = Self.filling(current, from: last)
        if let last, Self.same(device, last) {
            reported[device.deviceID]?.device = device
            return nil
        }
        reported[device.deviceID] = Entry(device: device, at: report.takenAt)
        if let last {
            let before = Self.values(last)
            for index in device.readings.indices {
                let reading = device.readings[index]
                if let old = before[Self.key(reading)], old.count == 1, old[0] != reading.value {
                    device.readings[index].previous = old[0]
                }
            }
        }
        var changed = report
        changed.devices = [device]
        return changed
    }

    /// The unchanged devices to report again this publish: of `home`'s devices
    /// last reported before `start`, the one reported longest ago and any
    /// reported longer ago than `HomeDataSpec.reannounceAfter`.
    public mutating func due(in home: Snapshot, before start: Date) -> [Snapshot] {
        startOverIfNew(home)
        let waiting = home.devices.compactMap { reported[$0.deviceID] }
            .filter { $0.at < start }
            .sorted { ($0.at, $0.device.deviceID) < ($1.at, $1.device.deviceID) }
        return waiting.enumerated().compactMap { index, entry -> Snapshot? in
            guard index == 0 || home.takenAt.timeIntervalSince(entry.at) >= HomeDataSpec.reannounceAfter else { return nil }
            reported[entry.device.deviceID]?.at = home.takenAt
            var again = home
            again.devices = [entry.device]
            return again
        }
    }

    /// No relay took the device's report, so the next publish sends it again.
    public mutating func forget(_ deviceID: String) {
        reported[deviceID] = nil
    }

    /// A new owner, reader, home name or location goes out with every device.
    private mutating func startOverIfNew(_ report: Snapshot) {
        var header = report
        header.devices = []
        header.takenAt = .distantPast
        guard header != envelope else { return }
        envelope = header
        reported = [:]
    }

    /// `device` with what did not answer this time as last reported: a
    /// missing answer is not a change.
    private static func filling(_ device: Device, from last: Device?) -> Device {
        guard let last else { return device }
        var filled = device
        let answered = Set(device.readings.map(key))
        filled.readings += last.readings.filter { !answered.contains(key($0)) }
        if var battery = device.battery, let before = last.battery {
            battery.level = battery.level ?? before.level
            battery.charging = battery.charging ?? before.charging
            filled.battery = battery
        } else {
            filled.battery = device.battery ?? last.battery
        }
        return filled
    }

    /// Whether two views of a device differ only in when their values were observed.
    private static func same(_ a: Device, _ b: Device) -> Bool {
        var (left, right) = (a, b)
        left.readings = []
        right.readings = []
        return left == right && values(a) == values(b)
    }

    private static func key(_ reading: Reading) -> [String] {
        [reading.serviceType, reading.service, reading.characteristicType]
    }

    /// Values by reading. A device may have two services of one type and
    /// name, so a key can hold more than one.
    private static func values(_ device: Device) -> [[String]: [ReadingValue]] {
        Dictionary(grouping: device.readings, by: key).mapValues { $0.map(\.value) }
    }
}
