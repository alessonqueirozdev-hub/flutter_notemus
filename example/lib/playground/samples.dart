// The bundled sample scores. They are assets, fetched only when opened, so
// none of them weighs on the first load. Every one is in the public domain or
// CC0-1.0; THIRD_PARTY_LICENSES.md lists where each came from.

/// One bundled score.
class PlaygroundSample {
  const PlaygroundSample({
    required this.id,
    required this.title,
    required this.kind,
    required this.description,
    required this.fileName,
    required this.credit,
  });

  /// The `?sample=` value of its deep link.
  final String id;
  final String title;

  /// What it shows off: "Piano", "Guitar tab"...
  final String kind;
  final String description;

  /// The file under `assets/samples/`; its extension picks the importer.
  final String fileName;

  /// Composer, source and licence, shown under the title.
  final String credit;

  String get assetPath => 'assets/samples/$fileName';

  /// The upper-case extension, shown as the format badge.
  String get badge => fileName.substring(fileName.lastIndexOf('.') + 1);
}

/// The gallery, in display order. The first one opens when no deep link
/// names another.
const List<PlaygroundSample> kPlaygroundSamples = [
  PlaygroundSample(
    id: 'fur-elise',
    title: 'Für Elise',
    kind: 'Piano',
    description: 'Grand staff, sixteenth-note beams and a pickup bar, read '
        'from Humdrum **kern.',
    fileName: 'fur_elise.krn',
    credit: 'Beethoven, 1810 · public domain',
  ),
  PlaygroundSample(
    id: 'das-wandern',
    title: 'Das Wandern',
    kind: 'Song with lyrics',
    description: 'Voice and piano from Die schöne Müllerin, with two '
        'verses of lyrics, opened from a MuseScore 2 file.',
    fileName: 'das_wandern.mscx',
    credit: 'Schubert, 1823 · OpenScore Lieder (CC0)',
  ),
  PlaygroundSample(
    id: 'blues-lick',
    title: 'Blues Lick in A',
    kind: 'Guitar tab',
    description: 'Two Guitar Pro tracks: bends, hammer-ons, pull-offs, '
        'slides, palm mutes, a harmonic, slap and pop.',
    fileName: 'blues_lick.gp',
    credit: 'Written for this playground · CC0',
  ),
  PlaygroundSample(
    id: 'old-hundredth',
    title: 'Old Hundredth',
    kind: 'Chorale',
    description: 'Four voices with lyrics and fermatas, from **kern.',
    fileName: 'old_hundredth.krn',
    credit: 'Bourgeois, 1551; text Ken, 1674 · public domain',
  ),
  PlaygroundSample(
    id: 'chant',
    title: 'Chant incipits',
    kind: 'Gregorian chant',
    description: 'Square notation in the Greciliae font, from GABC.',
    fileName: 'kyrie.gabc',
    credit: 'Kyrie, Sanctus, Alleluia, Veni Creator · public domain',
  ),
  PlaygroundSample(
    id: 'greensleeves',
    title: 'Greensleeves',
    kind: 'Lead sheet',
    description: 'Melody with chord symbols, repeats and ties, from MEI.',
    fileName: 'greensleeves.mei',
    credit: 'Traditional, 16th century · public domain',
  ),
  PlaygroundSample(
    id: 'songbook',
    title: 'Folk songbook',
    kind: 'Multi-tune ABC',
    description: 'Four tunes in one ABC file: pick one from the tune menu.',
    fileName: 'songbook.abc',
    credit: 'Traditional · public domain',
  ),
  PlaygroundSample(
    id: 'ode-to-joy',
    title: 'Ode to Joy',
    kind: 'Piano (MusicXML)',
    description: 'Two staves with tempo and dynamics, read from MusicXML.',
    fileName: 'ode_to_joy.musicxml',
    credit: 'Beethoven, 1824 · public domain',
  ),
];

/// The sample whose deep-link id is [id], or null.
PlaygroundSample? sampleById(String? id) {
  if (id == null) return null;
  for (final sample in kPlaygroundSamples) {
    if (sample.id == id) return sample;
  }
  return null;
}
