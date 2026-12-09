// lib/core/dynamic.dart

import 'musical_element.dart';
import 'text.dart';

/// Tipos de dynamics musicais
enum DynamicType {
  // Básicas
  pianississimo,
  pianissimo,
  piano,
  mezzoPiano,
  mezzoForte,
  forte,
  fortissimo,
  fortississimo,

  // Extremas
  pppp,
  ppppp,
  pppppp,
  ffff,
  fffff,
  ffffff,

  // Abreviações
  ppp,
  pp,
  p,
  mp,
  mf,
  f,
  ff,
  fff,

  // Especiais
  sforzando,
  sforzandoFF,
  sforzandoPiano,
  sforzandoPianissimo,
  rinforzando,
  fortePiano,
  crescendo,
  diminuendo,
  niente,

  // Dynamics especiais
  subito,
  possibile,
  menoMosso,
  piuMosso,
  custom,
}

/// Representa a indicação dynamic
class Dynamic extends MusicalElement {
  final DynamicType type;
  final String? customText;
  final bool isHairpin;
  final double? length;

  /// Which side of the staff the mark goes on, as the source asked for it
  /// (MusicXML `<direction placement>`, MEI `@place`).
  ///
  /// Null leaves the choice to the engraver: below the staff for an
  /// instrument, above it for a vocal staff that carries lyrics (Gould,
  /// *Behind Bars*), see `MarkPlacementStyle`.
  final TextPlacement? placement;

  /// False for a mark that is part of the music but not printed (MusicXML
  /// `print-object="no"`): it still counts for playback, it is never drawn.
  final bool visible;

  Dynamic({
    required this.type,
    this.customText,
    this.isHairpin = false,
    this.length,
    this.placement,
    this.visible = true,
  });
}
