// A GABC chant in square notation. Loaded on demand (`deferred as chant`), so
// the Greciliae font and its glyph table are fetched only when a chant opens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_notemus/flutter_notemus.dart' hide Duration;

class PlaygroundChantView extends StatelessWidget {
  const PlaygroundChantView({
    super.key,
    required this.gabc,
    this.dark = false,
    this.staffSpace = 12,
  });

  final String gabc;
  final bool dark;
  final double staffSpace;

  @override
  Widget build(BuildContext context) {
    final color = dark ? const Color(0xFFE5E7EB) : const Color(0xFF1F2937);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ChantScore.fromGabc(
        gabc,
        theme: GregorianTheme(color: color, staffSpace: staffSpace),
      ),
    );
  }
}
