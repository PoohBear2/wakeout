import Foundation

/// The arithmetic of the alarm's volume lock, kept free of UIKit and the
/// audio session so it can be tested with nothing but numbers
/// (Tests/EngineTests).
///
/// The lock has two layers:
///   1. the iPhone's volume is written back to the locked level the moment
///      it is seen to move (`needsPin`);
///   2. until that write lands — and for as long as it cannot land — the
///      ringer's own gain cancels what it can of the difference
///      (`compensation`), so a press that makes the phone LOUDER is undone
///      in the audio itself, not just a moment later.
///
/// A press that makes the phone QUIETER cannot be cancelled by gain (the
/// ringer already plays at full scale); that direction is held by layer 1.
enum VolumeLockPolicy {
    /// One press of a volume button moves the level by this much.
    static let buttonStep: Float = 1.0 / 16.0

    /// How far the level may sit from the lock before it is put back: a
    /// third of one button step, so a single press is always caught while
    /// rounding in the reported level never causes a write.
    static let tolerance: Float = buttonStep / 3

    /// Has the level left the lock?
    static func needsPin(actual: Float, target: Float) -> Bool {
        abs(actual - target) > tolerance
    }

    /// The ringer gain (0…1) that brings a too-loud system level back to
    /// what the locked level sounds like. Loudness follows roughly the
    /// square of the slider position, so the correction is the squared
    /// ratio. 1 when the level is on or under the lock.
    static func compensation(actual: Float, target: Float) -> Float {
        guard actual > target + tolerance, actual > 0 else { return 1 }
        let ratio = max(0, target) / actual
        return min(1, ratio * ratio)
    }
}
