import CoreGraphics

/// Posts synthetic key events tagged with a marker in `eventSourceUserData`,
/// so `HotkeyEngine`'s tap can recognise and ignore them.
///
/// Posting arrives in Checkpoint 6; the marker is defined now because the tap already checks it.
enum KeySynth {
    /// Arbitrary tag ("CLIPSLOT" in ASCII) written into `eventSourceUserData` on every event we post.
    static let marker: Int64 = 0x434C_4950_534C_4F54
}
