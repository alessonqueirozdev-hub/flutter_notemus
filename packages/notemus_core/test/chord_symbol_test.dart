import 'package:notemus_core/notemus_core.dart';
import 'package:test/test.dart';

void main() {
  group('ChordSymbol.parse', () {
    final cases = <String, (String, ChordKind, List<ChordDegree>, String?)>{
      'C': ('C', ChordKind.major, [], null),
      'Cm': ('C', ChordKind.minor, [], null),
      'C-7': ('C', ChordKind.minorSeventh, [], null),
      'F#m7b5': ('F#', ChordKind.halfDiminished, [], null),
      'Cø7': ('C', ChordKind.halfDiminished, [], null),
      'Bbmaj7': ('Bb', ChordKind.majorSeventh, [], null),
      'CΔ7': ('C', ChordKind.majorSeventh, [], null),
      'CΔ': ('C', ChordKind.majorSeventh, [], null),
      'C°7': ('C', ChordKind.diminishedSeventh, [], null),
      'Cdim': ('C', ChordKind.diminished, [], null),
      'C+': ('C', ChordKind.augmented, [], null),
      'Caug7': ('C', ChordKind.augmentedSeventh, [], null),
      'C7': ('C', ChordKind.dominant, [], null),
      'C9': ('C', ChordKind.dominantNinth, [], null),
      'C13': ('C', ChordKind.dominant13th, [], null),
      'C5': ('C', ChordKind.power, [], null),
      'C6': ('C', ChordKind.majorSixth, [], null),
      'C6/9': ('C', ChordKind.majorSixth, [ChordDegree.add(9)], null),
      'Cadd9': ('C', ChordKind.major, [ChordDegree.add(9)], null),
      'Cm(maj7)': ('C', ChordKind.majorMinor, [], null),
      'CmMaj7': ('C', ChordKind.majorMinor, [], null),
      'C7sus4': (
        'C',
        ChordKind.suspendedFourth,
        [ChordDegree.add(7, -1)],
        null,
      ),
      'Csus2': ('C', ChordKind.suspendedSecond, [], null),
      'Db13sus4': (
        'Db',
        ChordKind.suspendedFourth,
        [ChordDegree.add(7, -1), ChordDegree.add(9), ChordDegree.add(13)],
        null,
      ),
      'G9sus4': (
        'G',
        ChordKind.suspendedFourth,
        [ChordDegree.add(7, -1), ChordDegree.add(9)],
        null,
      ),
      'C7(b9,#11)': (
        'C',
        ChordKind.dominant,
        [ChordDegree(9, -1), ChordDegree(11, 1)],
        null,
      ),
      'C7b9': ('C', ChordKind.dominant, [ChordDegree(9, -1)], null),
      'C7no3': ('C', ChordKind.dominant, [ChordDegree.subtract(3)], null),
      'C/E': ('C', ChordKind.major, [], 'E'),
      'Ebm7/Db': ('Eb', ChordKind.minorSeventh, [], 'Db'),
      'G7alt': ('G', ChordKind.dominant, [], null),
    };
    cases.forEach((text, want) {
      test(text, () {
        final c = ChordSymbol.parse(text);
        expect(c.root.toString(), want.$1);
        expect(c.kind, want.$2);
        expect(c.degrees, want.$3);
        expect(c.bass?.toString(), want.$4);
        expect(c.type, TextType.chord);
        // The ASCII spelling reads back to the same symbol.
        final again = ChordSymbol.parse(c.text);
        expect(again.root, c.root);
        expect(again.kind, c.kind);
        expect(again.degrees, c.degrees);
        expect(again.bass, c.bass);
        expect(again.kindText, c.kindText);
      });
    });

    test('no chord and literals', () {
      expect(ChordSymbol.parse('N.C.').isNoChord, isTrue);
      expect(ChordSymbol.parse('N.C.').text, 'N.C.');
      final lit = ChordSymbol.parse('Intro');
      expect(lit.isLiteral, isTrue);
      expect(lit.text, 'Intro');
      final odd = ChordSymbol.parse('Cfoo');
      expect(odd.root, const ChordStep('C'));
      expect(odd.kind, ChordKind.other);
      expect(odd.text, 'Cfoo');
    });
  });

  group('typesetting', () {
    String plain(String t, [ChordSymbolStyle s = const ChordSymbolStyle()]) =>
        ChordSymbolTypesetter.plainText(
          ChordSymbolTypesetter.runs(ChordSymbol.parse(t), s),
        );
    test('standard, jazz and classic spellings', () {
      expect(plain('Bbmaj7'), 'B♭maj7');
      expect(plain('F#m7b5/E'), 'F♯m7♭5/E');
      expect(plain('G7(b9,#11)'), 'G7(♭9,♯11)');
      expect(plain('Db13sus4'), 'D♭13sus4');
      expect(plain('C6/9'), 'C6/9');
      expect(plain('N.C.'), 'N.C.');
      const jazz = ChordSymbolStyle.jazz();
      expect(plain('Cm7', jazz), 'C–7');
      expect(plain('Cmaj7', jazz), 'CΔ7');
      expect(plain('Cm7b5', jazz), 'Cø7');
      expect(plain('Cdim7', jazz), 'C°7');
      const classic = ChordSymbolStyle.classic();
      expect(plain('Cm7', classic), 'Cmin7');
      expect(plain('Caug', classic), 'Caug');
    });
    test('the extension is a superscript, the root is not', () {
      final runs = ChordSymbolTypesetter.runs(ChordSymbol.parse('Ebm9'));
      expect(runs.first.text, 'E');
      expect(runs.first.superscript, isFalse);
      expect(runs[1].glyph, 'csymAccidentalFlat');
      expect(runs.last.superscript, isTrue);
    });
  });

  group('transposition', () {
    test('respells root and bass by interval', () {
      final c = ChordSymbol.parse('Bbmaj7/D');
      // Up a major second: C, E.
      final t = c.transposed(1, 2);
      expect(t.text, 'Cmaj7/E');
      // Down a minor third from F#m7b5: D#m7b5.
      expect(ChordSymbol.parse('F#m7b5').transposed(-2, -3).text, 'D#m7b5');
      // Up a minor second, letter changes: Db.
      expect(ChordSymbol.parse('C7').transposed(1, 1).text, 'Db7');
      expect(ChordSymbol.noChord().transposed(1, 2).isNoChord, isTrue);
    });
  });
}
