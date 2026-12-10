// lib/src/layout/page_format.dart
//
// The physical page a score is engraved on: paper size, orientation, margins
// and the size of the staff, in real units. Everything here is plain data;
// [PagePlanner] (page_planner.dart) distributes systems onto pages of this
// format, and the renderers in package:flutter_notemus draw them.

import 'vertical_spacing.dart';

/// A length unit for page dimensions.
enum PageUnit {
  /// Millimetres.
  millimetre(1.0),

  /// Inches (25.4 mm).
  inch(25.4),

  /// PostScript points (1/72 inch).
  point(25.4 / 72.0);

  const PageUnit(this.millimetres);

  /// How many millimetres one unit is.
  final double millimetres;
}

/// Portrait (taller than wide) or landscape.
enum PageOrientation {
  /// Taller than wide.
  portrait,

  /// Wider than tall.
  landscape,
}

/// A sheet of paper, in millimetres, as named in its standard (always
/// stated portrait: width ≤ height for the named sizes).
class PaperSize {
  /// A paper of [widthMm] × [heightMm] millimetres.
  const PaperSize.mm(this.widthMm, this.heightMm, {this.name})
    : assert(widthMm > 0 && heightMm > 0);

  /// A paper of [width] × [height] in [unit].
  factory PaperSize.custom(
    double width,
    double height, {
    PageUnit unit = PageUnit.millimetre,
    String? name,
  }) => PaperSize.mm(
    width * unit.millimetres,
    height * unit.millimetres,
    name: name,
  );

  /// ISO A3, 297 × 420 mm.
  static const a3 = PaperSize.mm(297, 420, name: 'A3');

  /// ISO A4, 210 × 297 mm.
  static const a4 = PaperSize.mm(210, 297, name: 'A4');

  /// ISO A5, 148 × 210 mm.
  static const a5 = PaperSize.mm(148, 210, name: 'A5');

  /// ISO B4, 250 × 353 mm, a common size for orchestral parts.
  static const b4 = PaperSize.mm(250, 353, name: 'B4');

  /// US Letter, 8.5 × 11 in.
  static const letter = PaperSize.mm(215.9, 279.4, name: 'Letter');

  /// US Legal, 8.5 × 14 in.
  static const legal = PaperSize.mm(215.9, 355.6, name: 'Legal');

  /// US Tabloid, 11 × 17 in.
  static const tabloid = PaperSize.mm(279.4, 431.8, name: 'Tabloid');

  /// Width in millimetres.
  final double widthMm;

  /// Height in millimetres.
  final double heightMm;

  /// The standard name ("A4", "Letter"), or null for a custom size.
  final String? name;

  @override
  bool operator ==(Object other) =>
      other is PaperSize &&
      other.widthMm == widthMm &&
      other.heightMm == heightMm;

  @override
  int get hashCode => Object.hash(widthMm, heightMm);

  @override
  String toString() =>
      'PaperSize(${name ?? 'custom'}, ${widthMm.toStringAsFixed(1)} × '
      '${heightMm.toStringAsFixed(1)} mm)';
}

/// The four page margins, in millimetres.
class PageMargins {
  /// Margins of [top], [bottom], [left] and [right] millimetres.
  const PageMargins.mm({
    required this.top,
    required this.bottom,
    required this.left,
    required this.right,
  }) : assert(top >= 0 && bottom >= 0 && left >= 0 && right >= 0);

  /// The same margin, [mm] millimetres, on every side.
  const PageMargins.all(double mm)
    : this.mm(top: mm, bottom: mm, left: mm, right: mm);

  /// Margins in [unit].
  factory PageMargins.custom({
    required double top,
    required double bottom,
    required double left,
    required double right,
    PageUnit unit = PageUnit.millimetre,
  }) => PageMargins.mm(
    top: top * unit.millimetres,
    bottom: bottom * unit.millimetres,
    left: left * unit.millimetres,
    right: right * unit.millimetres,
  );

  /// Top margin, mm.
  final double top;

  /// Bottom margin, mm.
  final double bottom;

  /// Left margin, mm.
  final double left;

  /// Right margin, mm.
  final double right;

  @override
  bool operator ==(Object other) =>
      other is PageMargins &&
      other.top == top &&
      other.bottom == bottom &&
      other.left == left &&
      other.right == right;

  @override
  int get hashCode => Object.hash(top, bottom, left, right);
}

/// The size of a five-line staff: the distance from its bottom line to its
/// top line (four staff spaces).
class StaffSize {
  /// A staff [heightMm] millimetres high.
  const StaffSize.mm(this.heightMm) : assert(heightMm > 0);

  /// A staff [height] high in [unit].
  factory StaffSize.custom(double height, {PageUnit unit = PageUnit.inch}) =>
      StaffSize.mm(height * unit.millimetres);

  /// The traditional engravers' rastral sizes, 0 (largest) to 8, as
  /// tabulated in Elaine Gould, *Behind Bars*: staff heights in
  /// millimetres.
  static const List<double> rastralHeightsMm = [
    9.2, 7.9, 7.4, 7.0, 6.5, 6.0, 5.5, 4.8, 3.7, //
  ];

  /// Rastral size [number] (0–8). Size 3 (7.0 mm) is usual for solo parts,
  /// 4 to 5 for piano and vocal music, 6 to 8 for scores.
  factory StaffSize.rastral(int number) {
    if (number < 0 || number >= rastralHeightsMm.length) {
      throw RangeError.range(number, 0, rastralHeightsMm.length - 1, 'number');
    }
    return StaffSize.mm(rastralHeightsMm[number]);
  }

  /// Staff height (four staff spaces), mm.
  final double heightMm;

  /// One staff space, mm.
  double get spaceMm => heightMm / 4.0;

  @override
  bool operator ==(Object other) =>
      other is StaffSize && other.heightMm == heightMm;

  @override
  int get hashCode => heightMm.hashCode;

  @override
  String toString() => 'StaffSize(${heightMm.toStringAsFixed(2)} mm)';
}

/// Which page numbers are printed.
enum PageNumbering {
  /// No page numbers.
  none,

  /// Every page but the first (the usual engraving convention: the title
  /// page carries none).
  skipFirst,

  /// Every page.
  all,
}

/// Where bar numbers are printed.
enum MeasureNumbering {
  /// Never.
  none,

  /// At the start of every system after the first (the usual convention).
  everySystem,
}

/// A page format: paper, orientation, margins, staff size, and what is
/// printed around the music.
///
/// All lengths are millimetres. A renderer picks a resolution (logical
/// pixels or points per millimetre); [staffSpaceAt] and [lengthAt] convert.
///
/// ```dart
/// final format = PageFormat(
///   paper: PaperSize.a4,
///   staffSize: StaffSize.rastral(4),
///   pageNumbering: PageNumbering.skipFirst,
/// );
/// ```
class PageFormat {
  /// A page format. The defaults are an A4 portrait page with 15 mm margins
  /// (20 mm at the bottom), a 7 mm staff, a title block on the first page,
  /// page numbers from the second page on, and bar numbers at each system.
  const PageFormat({
    this.paper = PaperSize.a4,
    this.orientation = PageOrientation.portrait,
    this.margins = const PageMargins.mm(
      top: 15,
      bottom: 20,
      left: 15,
      right: 15,
    ),
    this.staffSize = const StaffSize.mm(7.0),
    this.headerHeightMm = 0.0,
    this.footerHeightMm = 8.0,
    this.pageNumbering = PageNumbering.skipFirst,
    this.firstPageNumber = 1,
    this.titleBlock = true,
    this.measureNumbering = MeasureNumbering.everySystem,
    this.hideEmptyStaves = false,
    this.systemGapSpaces = 8.0,
    this.maxSystemGapFactor = 2.5,
    this.justifyLastPageFill = 0.7,
    this.verticalSpacing = const VerticalSpacing(),
    this.headerText,
    this.footerText,
  }) : assert(systemGapSpaces >= 0),
       assert(maxSystemGapFactor >= 1),
       assert(justifyLastPageFill >= 0 && justifyLastPageFill <= 1);

  /// The paper.
  final PaperSize paper;

  /// Portrait or landscape.
  final PageOrientation orientation;

  /// The margins around the printable area.
  final PageMargins margins;

  /// The staff size, which fixes the staff space and therefore the scale of
  /// everything musical.
  final StaffSize staffSize;

  /// Height reserved at the top of every page's printable area for a running
  /// header, mm. 0 for none.
  final double headerHeightMm;

  /// Height reserved at the bottom of every page's printable area for the
  /// footer (page number, copyright), mm.
  final double footerHeightMm;

  /// Which pages show their number.
  final PageNumbering pageNumbering;

  /// Number of the first page.
  final int firstPageNumber;

  /// Whether the first page opens with the title, subtitle, composer and
  /// lyricist from the score's metadata.
  final bool titleBlock;

  /// Where bar numbers are printed.
  final MeasureNumbering measureNumbering;

  /// Whether a staff with nothing but rests in a system is left out of that
  /// system ("hide empty staves"). The first system always shows every staff.
  final bool hideEmptyStaves;

  /// The least distance between two systems on a page, in staff spaces: from
  /// the lowest ink of one to the highest ink of the next.
  final double systemGapSpaces;

  /// Vertical justification stretches the gaps between systems to fill the
  /// page, but never past this multiple of [systemGapSpaces]. A page that
  /// would need more is left with space at the bottom.
  final double maxSystemGapFactor;

  /// The last page is justified only when its systems already fill at least
  /// this fraction of its height; otherwise they keep the least gap and stay
  /// at the top.
  final double justifyLastPageFill;

  /// How far apart the staves of a system are drawn, and how far apart two
  /// systems must be at least: adaptive by default (the distances grow with
  /// the ink, marks included), [VerticalSpacing.fixed] for the fixed
  /// distances used before.
  final VerticalSpacing verticalSpacing;

  /// A running header printed at the top of every page after the first, in
  /// the space [headerHeightMm] reserves (none when that is 0). The
  /// placeholders `{page}`, `{pages}`, `{title}` and `{composer}` are
  /// replaced; see [expand].
  final String? headerText;

  /// A footer printed at the bottom of every page, left of the page number
  /// area, with the same placeholders as [headerText].
  final String? footerText;

  /// [template] with `{page}`, `{pages}`, `{title}` and `{composer}`
  /// replaced (a missing title or composer becomes empty text).
  static String expand(
    String template, {
    required int page,
    required int pages,
    String? title,
    String? composer,
  }) => template
      .replaceAll('{page}', '$page')
      .replaceAll('{pages}', '$pages')
      .replaceAll('{title}', title ?? '')
      .replaceAll('{composer}', composer ?? '');

  /// Page width in mm, after the orientation.
  double get widthMm =>
      orientation == PageOrientation.portrait ? _short : _long;

  /// Page height in mm, after the orientation.
  double get heightMm =>
      orientation == PageOrientation.portrait ? _long : _short;

  double get _short =>
      paper.widthMm < paper.heightMm ? paper.widthMm : paper.heightMm;
  double get _long =>
      paper.widthMm < paper.heightMm ? paper.heightMm : paper.widthMm;

  /// Width of the printable area (inside the margins), mm.
  double get contentWidthMm => widthMm - margins.left - margins.right;

  /// Height of the printable area left for music and the title block, after
  /// the margins, header and footer, mm.
  double get contentHeightMm =>
      heightMm - margins.top - margins.bottom - headerHeightMm - footerHeightMm;

  /// One staff space, mm.
  double get staffSpaceMm => staffSize.spaceMm;

  /// Width of the printable area in staff spaces: what the line breaker
  /// fills.
  double get contentWidthSpaces => contentWidthMm / staffSpaceMm;

  /// Height of the music area in staff spaces.
  double get contentHeightSpaces => contentHeightMm / staffSpaceMm;

  /// The staff space, in output units, for a renderer working at
  /// [unitsPerMm] units per millimetre (for PDF points, 72 / 25.4).
  double staffSpaceAt(double unitsPerMm) => staffSpaceMm * unitsPerMm;

  /// [mm] converted to output units at [unitsPerMm].
  double lengthAt(double mm, double unitsPerMm) => mm * unitsPerMm;

  /// Whether page [pageIndex] (0-based) prints its number.
  bool showsNumberOn(int pageIndex) => switch (pageNumbering) {
    PageNumbering.none => false,
    PageNumbering.skipFirst => pageIndex > 0,
    PageNumbering.all => true,
  };

  /// A copy with the given fields replaced.
  PageFormat copyWith({
    PaperSize? paper,
    PageOrientation? orientation,
    PageMargins? margins,
    StaffSize? staffSize,
    double? headerHeightMm,
    double? footerHeightMm,
    PageNumbering? pageNumbering,
    int? firstPageNumber,
    bool? titleBlock,
    MeasureNumbering? measureNumbering,
    bool? hideEmptyStaves,
    double? systemGapSpaces,
    double? maxSystemGapFactor,
    double? justifyLastPageFill,
    VerticalSpacing? verticalSpacing,
    String? headerText,
    String? footerText,
  }) => PageFormat(
    paper: paper ?? this.paper,
    orientation: orientation ?? this.orientation,
    margins: margins ?? this.margins,
    staffSize: staffSize ?? this.staffSize,
    headerHeightMm: headerHeightMm ?? this.headerHeightMm,
    footerHeightMm: footerHeightMm ?? this.footerHeightMm,
    pageNumbering: pageNumbering ?? this.pageNumbering,
    firstPageNumber: firstPageNumber ?? this.firstPageNumber,
    titleBlock: titleBlock ?? this.titleBlock,
    measureNumbering: measureNumbering ?? this.measureNumbering,
    hideEmptyStaves: hideEmptyStaves ?? this.hideEmptyStaves,
    systemGapSpaces: systemGapSpaces ?? this.systemGapSpaces,
    maxSystemGapFactor: maxSystemGapFactor ?? this.maxSystemGapFactor,
    justifyLastPageFill: justifyLastPageFill ?? this.justifyLastPageFill,
    verticalSpacing: verticalSpacing ?? this.verticalSpacing,
    headerText: headerText ?? this.headerText,
    footerText: footerText ?? this.footerText,
  );

  @override
  bool operator ==(Object other) =>
      other is PageFormat &&
      other.paper == paper &&
      other.orientation == orientation &&
      other.margins == margins &&
      other.staffSize == staffSize &&
      other.headerHeightMm == headerHeightMm &&
      other.footerHeightMm == footerHeightMm &&
      other.pageNumbering == pageNumbering &&
      other.firstPageNumber == firstPageNumber &&
      other.titleBlock == titleBlock &&
      other.measureNumbering == measureNumbering &&
      other.hideEmptyStaves == hideEmptyStaves &&
      other.systemGapSpaces == systemGapSpaces &&
      other.maxSystemGapFactor == maxSystemGapFactor &&
      other.justifyLastPageFill == justifyLastPageFill &&
      other.verticalSpacing == verticalSpacing &&
      other.headerText == headerText &&
      other.footerText == footerText;

  @override
  int get hashCode => Object.hash(
    paper,
    orientation,
    margins,
    staffSize,
    headerHeightMm,
    footerHeightMm,
    pageNumbering,
    firstPageNumber,
    titleBlock,
    measureNumbering,
    hideEmptyStaves,
    systemGapSpaces,
    maxSystemGapFactor,
    justifyLastPageFill,
    verticalSpacing,
    headerText,
    footerText,
  );
}
