// packages/notemus_core/lib/src/rendering/stem_decision.dart

import '../../core/core.dart';

/// The voice number whose parity decides a stem, once the layout's own
/// decision ([decided], `LayoutEngine.stemDirectionOf`) is taken into account.
///
/// * [StemDirection.up] and [StemDirection.down] answer for themselves (as
///   voices 1 and 2 would).
/// * [StemDirection.auto] means a single-line passage: no voice decides, the
///   caller applies the positional rule — and must NOT fall back to the
///   element's own voice number, which is what made every unbeamed stem of an
///   imported monophonic voice 1 point up.
/// * `null` (no decision: an element laid out by hand) keeps the older rule,
///   [voiceNumber] and then [elementVoice].
int? stemVoiceFor(
  StemDirection? decided,
  int? voiceNumber,
  int? elementVoice,
) => switch (decided) {
  StemDirection.up => 1,
  StemDirection.down => 2,
  StemDirection.auto => null,
  null => voiceNumber ?? elementVoice,
};
