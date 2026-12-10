/// Preferences configuráveis de spacing
///
/// Permite aos usuários ajustar o comportamento of the system de spacing
/// for balancear estética, densidade and legibilidade.
library;

import 'spacing_model.dart';

/// The rhythmic spacing law the layout engine applies.
///
/// See `doc/engraving/horizontal-spacing.md` for the rules and the
/// literature they come from.
enum SpacingLaw {
  /// The law of the 3.x releases: a gap of `3.5 * sqrt(duration / quarter)`
  /// staff spaces AFTER each note's own width, plus every accidental, lyric
  /// overhang and optical correction added on top, 3 spaces before each
  /// barline and 2.5 after it. Kept so an app that depends on the old look
  /// can ask for it ([SpacingPreferences.legacy]).
  legacy,

  /// Distance from one onset to the next as a function of the duration,
  /// relative to the shortest value in the system (Gould, Ross, Gourlay).
  /// Accidentals, dots, grace notes and lyrics only add room where the
  /// duration's own distance cannot hold them, so equal durations get equal
  /// space. The default.
  shortestRelative,
}

/// Preferences globais de spacing
///
/// Use this class for controlar o comportamento of the spacing engine
/// sem modificar o código interno.
class SpacingPreferences {
  /// Modelo matemático de spacing
  ///
  /// **Valores recomendados:**
  /// - `SpacingModel.squareRoot` (default): Melhor aproximação of the tabela de Gould
  /// - `SpacingModel.logarithmic`: For music very compacta
  /// - `SpacingModel.linear`: For uniformidade visual
  final SpacingModel model;

  /// Fator de spacing global (1.0 = normal)
  ///
  /// **Valores típicos:**
  /// - `0.8 - 1.0`: Music compacta (livros, pocket scores)
  /// - `1.0 - 1.5`: Music normal (performance parts)
  /// - `1.5 - 2.0`: Music espaçada (estudantes, pedagogia)
  /// - `2.0+`: Music very espaçada (Createsnças, iniciantes)
  final double spacingFactor;

  /// Preference de densidade (0.0 = apertado, 1.0 = espaçado)
  ///
  /// Controla o trade-off between compactação and clareza:
  /// - `0.0 - 0.3`: Máxima densidade (economizar papel)
  /// - `0.3 - 0.7`: Balanceado (default: 0.5)
  /// - `0.7 - 1.0`: Máxima clareza (facilitar leitura)
  final double densityPreference;

  /// Ativar compensação óptica
  ///
  /// Ajusta spacing based on:
  /// - Direction de stems
  /// - Transições de duração
  /// - Proximidade de accidentals
  ///
  /// **Recomendado: true** for aparência profissional
  final bool enableOpticalSpacing;

  /// Spacing mínimo between symbols (in staff spaces)
  ///
  /// **Valores típicos:**
  /// - `0.15 - 0.20`: Music very compacta
  /// - `0.25 - 0.30`: Normal (default: 0.25)
  /// - `0.35 - 0.50`: Espaçada
  final double minGap;

  /// Priorizar uniformidade vs. compactação (0.0 - 1.0)
  ///
  /// - `0.0`: Máxima compactação (minimizar width)
  /// - `0.5`: Balanceado
  /// - `1.0`: Máxima uniformidade (notes de same duração always iguais)
  ///
  /// **Recomendado: 0.7** for qualidade profissional
  final double consistencyWeight;

  /// Spacing de pausas relativo a notes (0.0 - 1.0)
  ///
  /// Elaine Gould recomenda 80% of the note spacing equivalentes
  ///
  /// **Default: 0.8**
  final double restSpacingRatio;

  /// Permitir sobreposition de symbols in casos extremos
  ///
  /// When false, forçará spacing mínimo same that afete proporções
  /// When true, permitirá leve sobreposition for manter proporções
  ///
  /// **Default: false** (segurança in first lugar)
  final bool allowSymbolOverlap;

  /// Ajuste de spacing for measures compostos (6/8, 9/8, 12/8)
  ///
  /// Adds space extra between pulsos ternários for clareza visual
  ///
  /// **Valores típicos:**
  /// - `0.0`: Sem ajuste
  /// - `0.1 - 0.15`: Subtle (default: 0.15)
  /// - `0.2 - 0.3`: Pronunciado
  final double compoundMeterPulseSpacing;

  /// Which rhythmic law the layout uses. [SpacingLaw.shortestRelative] by
  /// default; [SpacingLaw.legacy] reproduces the 3.x spacing exactly.
  final SpacingLaw law;

  /// [SpacingLaw.shortestRelative]: distance, in staff spaces, from one
  /// quarter note to the next when the quarter is the shortest value in the
  /// system. Every other distance derives from it (see [shortestHalvingRatio]
  /// and [model]).
  final double quarterSpace;

  /// [SpacingLaw.shortestRelative]: factor on the space of the SHORTEST value
  /// each time that value halves. With a quarter as the shortest value it
  /// gets [quarterSpace]; with a quaver as the shortest value the quaver gets
  /// `quarterSpace * shortestHalvingRatio`, with a semiquaver
  /// `quarterSpace * shortestHalvingRatio²`, and so on. Longer values then
  /// grow from the shortest one by [model] (`sqrt(d / shortest)` by default,
  /// a factor of √2 per doubling).
  final double shortestHalvingRatio;

  /// [SpacingLaw.shortestRelative]: least white space, in staff spaces,
  /// between the ink of two neighbouring events (notehead to notehead,
  /// notehead to accidental). Below this the duration's distance is widened.
  final double noteClearance;

  /// [SpacingLaw.shortestRelative]: least white space, in staff spaces,
  /// between two lyric syllables (a syllable's hyphen counts as its ink).
  final double lyricClearance;

  /// [SpacingLaw.shortestRelative]: space, in staff spaces, from a barline to
  /// the ink of the first event of the next measure.
  final double barlineSpaceAfter;

  /// [SpacingLaw.shortestRelative]: extra distance, in staff spaces, a
  /// barline adds between the last event of a measure and the first event of
  /// the next, on top of the last event's own duration distance.
  final double barlineAllowance;

  /// [SpacingLaw.shortestRelative]: least space, in staff spaces, between the
  /// ink of the last event of a measure and its barline.
  final double barlineSpaceBefore;

  const SpacingPreferences({
    this.model = SpacingModel.squareRoot,
    this.spacingFactor = 1.5,
    this.densityPreference = 0.5,
    this.enableOpticalSpacing = true,
    this.minGap = 0.25,
    this.consistencyWeight = 0.7,
    this.restSpacingRatio = 0.8,
    this.allowSymbolOverlap = false,
    this.compoundMeterPulseSpacing = 0.15,
    this.law = SpacingLaw.shortestRelative,
    this.quarterSpace = defaultQuarterSpace,
    this.shortestHalvingRatio = defaultShortestHalvingRatio,
    this.noteClearance = defaultNoteClearance,
    this.lyricClearance = defaultLyricClearance,
    this.barlineSpaceAfter = defaultBarlineSpaceAfter,
    this.barlineAllowance = defaultBarlineAllowance,
    this.barlineSpaceBefore = defaultBarlineSpaceBefore,
  });

  /// Default [quarterSpace].
  static const double defaultQuarterSpace = 2.9;

  /// Default [shortestHalvingRatio].
  static const double defaultShortestHalvingRatio = 0.76;

  /// Default [noteClearance].
  static const double defaultNoteClearance = 0.4;

  /// Default [lyricClearance].
  static const double defaultLyricClearance = 0.6;

  /// Default [barlineSpaceAfter].
  static const double defaultBarlineSpaceAfter = 1.2;

  /// Default [barlineAllowance].
  static const double defaultBarlineAllowance = 1.0;

  /// Default [barlineSpaceBefore].
  static const double defaultBarlineSpaceBefore = 0.9;

  /// The spacing of the 3.x releases, bit for bit ([SpacingLaw.legacy]).
  static const SpacingPreferences legacy = SpacingPreferences(
    law: SpacingLaw.legacy,
  );

  /// Whether this is the [SpacingLaw.legacy] law.
  bool get isLegacy => law == SpacingLaw.legacy;

  /// Preferences for music compacta (economizar space)
  static const SpacingPreferences compact = SpacingPreferences(
    spacingFactor: 1.0,
    densityPreference: 0.2,
    minGap: 0.20,
    consistencyWeight: 0.5,
  );

  /// Preferences for music normal (balanceada)
  static const SpacingPreferences normal = SpacingPreferences(
    spacingFactor: 1.5,
    densityPreference: 0.5,
    minGap: 0.25,
    consistencyWeight: 0.7,
  );

  /// Preferences for music espaçada (máxima legibilidade)
  static const SpacingPreferences spacious = SpacingPreferences(
    spacingFactor: 2.0,
    densityPreference: 0.8,
    minGap: 0.35,
    consistencyWeight: 0.9,
  );

  /// Preferences for pedagogia (estudantes/Createsnças)
  static const SpacingPreferences pedagogical = SpacingPreferences(
    spacingFactor: 2.5,
    densityPreference: 0.9,
    minGap: 0.40,
    consistencyWeight: 1.0,
    compoundMeterPulseSpacing: 0.25,
  );

  /// criar cópia with modificações
  SpacingPreferences copyWith({
    SpacingModel? model,
    double? spacingFactor,
    double? densityPreference,
    bool? enableOpticalSpacing,
    double? minGap,
    double? consistencyWeight,
    double? restSpacingRatio,
    bool? allowSymbolOverlap,
    double? compoundMeterPulseSpacing,
    SpacingLaw? law,
    double? quarterSpace,
    double? shortestHalvingRatio,
    double? noteClearance,
    double? lyricClearance,
    double? barlineSpaceAfter,
    double? barlineAllowance,
    double? barlineSpaceBefore,
  }) {
    return SpacingPreferences(
      model: model ?? this.model,
      spacingFactor: spacingFactor ?? this.spacingFactor,
      densityPreference: densityPreference ?? this.densityPreference,
      enableOpticalSpacing: enableOpticalSpacing ?? this.enableOpticalSpacing,
      minGap: minGap ?? this.minGap,
      consistencyWeight: consistencyWeight ?? this.consistencyWeight,
      restSpacingRatio: restSpacingRatio ?? this.restSpacingRatio,
      allowSymbolOverlap: allowSymbolOverlap ?? this.allowSymbolOverlap,
      compoundMeterPulseSpacing:
          compoundMeterPulseSpacing ?? this.compoundMeterPulseSpacing,
      law: law ?? this.law,
      quarterSpace: quarterSpace ?? this.quarterSpace,
      shortestHalvingRatio: shortestHalvingRatio ?? this.shortestHalvingRatio,
      noteClearance: noteClearance ?? this.noteClearance,
      lyricClearance: lyricClearance ?? this.lyricClearance,
      barlineSpaceAfter: barlineSpaceAfter ?? this.barlineSpaceAfter,
      barlineAllowance: barlineAllowance ?? this.barlineAllowance,
      barlineSpaceBefore: barlineSpaceBefore ?? this.barlineSpaceBefore,
    );
  }
}

/// Constantes de spacing baseadas in SMuFL and práticas profissionais
class SpacingConstants {
  /// Tolerância for comparações de point flutuante
  static const double epsilon = 0.0001;

  /// Spacing de accidentals in music normal (staff spaces)
  static const double accidentalSpacingNormal = 0.5;

  /// Spacing de accidentals in music compacta (staff spaces)
  static const double accidentalSpacingCompact = 0.25;

  /// Spacing before de barline (staff spaces)
  static const double barlineSpaceBefore = 0.75;

  /// Spacing after de barline (staff spaces)
  static const double barlineSpaceAfter = 0.5;

  /// Spacing de barras duplas (before)
  static const double doubleBarSpaceBefore = 1.0;

  /// Spacing de barras duplas (after)
  static const double doubleBarSpaceAfter = 0.75;

  /// Spacing de barras de repetição (before)
  static const double repeatBarSpaceBefore = 1.25;

  /// Spacing de barras de repetição (after)
  static const double repeatBarSpaceAfter = 1.0;

  /// Spacing before de mudança de clef
  static const double clefChangeSpaceBefore = 0.5;

  /// Spacing after de mudança de clef
  static const double clefChangeSpaceAfter = 0.75;

  /// Slope máxima de bracket de tuplet (staff spaces)
  static const double maxTupletBracketSlope = 0.5;

  /// Gap between notes and bracket de tuplet (staff spaces)
  static const double tupletBracketGap = 0.75;

  /// Height dos ganchos of the bracket de tuplet (staff spaces)
  static const double tupletBracketHookHeight = 0.5;

  /// Offset of the extremidade right of the bracket (staff spaces)
  static const double tupletRightEdgeOffset = 0.25;

  /// Checks if dois valores are quase iguais (within of the tolerância)
  static bool almostEqual(double a, double b) {
    return (a - b).abs() < epsilon;
  }

  /// Arredonda value for múltiplos de 1/4 staff space
  ///
  /// Ensures alinhamento visual with a grade of the staff
  static double roundToQuarterStaffSpace(double value, double staffSpace) {
    final double quarterSpace = staffSpace * 0.25;
    return (value / quarterSpace).round() * quarterSpace;
  }

  /// Interpola linearmente between dois valores
  static double lerp(double a, double b, double t) {
    return a + (b - a) * t.clamp(0.0, 1.0);
  }
}
