import Foundation

/// Decodes the bitmask printed by `vcgencmd get_throttled` (e.g. `throttled=0x50005`).
///
/// 🧩 YOUR TURN — this is one of the exercises in README.md.
///
/// The Pi firmware packs eight yes/no facts into one number:
///
///   bit 0  under-voltage detected (right now)
///   bit 1  ARM frequency capped (right now)
///   bit 2  currently throttled
///   bit 3  soft temperature limit active (right now)
///   bit 16 under-voltage has occurred since boot
///   bit 17 frequency capping has occurred since boot
///   bit 18 throttling has occurred since boot
///   bit 19 soft temperature limit has occurred since boot
///
/// Implement `describe` so it returns one readable line per bit that is set,
/// e.g. `describe(0x50005)` -> ["Under-voltage now", "Throttled now",
/// "Under-voltage since boot", "Throttled since boot"].
///
/// Hint: `value & (1 << bit) != 0` tests a single bit.
/// Tests waiting for you: Tests/LabMonitorTests/ThrottleFlagsTests.swift
/// Until you write it, the System screen shows the raw hex value instead.
enum ThrottleFlags {
    static func describe(_ value: Int) -> [String] {
        // TODO: your implementation here
        return []
    }

    /// True when anything is happening *right now* (low 4 bits).
    static func isActive(_ value: Int) -> Bool { value & 0xF != 0 }
    /// True when something happened earlier since boot (bits 16–19).
    static func happenedSinceBoot(_ value: Int) -> Bool { value & 0xF0000 != 0 }
}
