/// The notation formats [NotationParser] reads.
///
/// [guitarPro] covers every Guitar Pro version (`.gp3`, `.gp4`, `.gp5`; GPX
/// and `.gp` are binary too): the importer tells them apart from the header,
/// so one value is enough. A Guitar Pro file is binary, so through the
/// String-based [NotationParser.parseStaff] it must arrive as Latin-1 text
/// (one character per byte); `NotationParser.parseStaffBytes` takes the bytes.
/// [humdrum] is a Humdrum document with `**kern` spines. [lilyPond] is a
/// LilyPond input file (`.ly`).
enum NotationFormat {
  json,
  musicXml,
  mei,
  guitarPro,
  abc,
  museScore,
  humdrum,
  lilyPond,
}
