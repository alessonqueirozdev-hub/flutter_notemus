// lib/src/export/band_painting.dart
//
// The drawing half of ScoreRasterizer's bands, shared with the vector
// exporters so that PNG, SVG and PDF paint the very same calls. Not exported.

import 'package:flutter/widgets.dart';

import '../layout/layout_engine.dart';
import '../rendering/staff_coordinate_system.dart';
import '../rendering/staff_renderer.dart';
import '../smufl/smufl_metadata_loader.dart';
import '../theme/music_score_theme.dart';
import 'score_rasterizer.dart';

/// Paints systems `firstSystem ..< firstSystem + systemCount` of a
/// single-staff [layout] in a band of `width x height` whose top is at logical
/// y [topLogicalY], on an opaque [background].
void paintStaffBand(
  Canvas canvas, {
  required StaffRasterLayout layout,
  required SmuflMetadata metadata,
  required MusicScoreTheme theme,
  required int firstSystem,
  required int systemCount,
  required double topLogicalY,
  required double width,
  required double height,
  required Color background,
}) {
  // Opaque page background: a PDF page under a transparent PNG would show
  // through, and printers do not like transparency.
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width, height),
    Paint()..color = background,
  );

  // Move the requested band to the top of the image.
  canvas.translate(0, -topLogicalY);

  final groups = <int, List<PositionedElement>>{};
  for (final element in layout.elements) {
    groups
        .putIfAbsent(element.system, () => <PositionedElement>[])
        .add(element);
  }

  final staffSpace = layout.staffSpace;
  for (var i = 0; i < systemCount; i++) {
    final systemIndex = firstSystem + i;
    final elements = groups[systemIndex];
    if (elements == null || elements.isEmpty) continue;

    final systemY =
        (systemIndex * staffSpace * ScoreRasterizer.systemHeightInStaffSpaces) +
        (staffSpace * 5.0);
    final renderer = StaffRenderer(
      coordinates: StaffCoordinateSystem(
        staffSpace: staffSpace,
        staffBaseline: Offset(0, systemY),
      ),
      metadata: metadata,
      theme: theme,
    );
    renderer.renderStaff(
      canvas,
      elements,
      Size(width, height),
      layoutEngine: layout.engine,
    );
  }
}

/// Paints the band `[topLogicalY, topLogicalY + height)` of a grand-staff
/// [layout], `width` wide, on an opaque [background].
void paintGroupBand(
  Canvas canvas, {
  required GroupRasterLayout layout,
  required double topLogicalY,
  required double width,
  required double height,
  required Color background,
}) {
  // Opaque page background: a PDF page under a transparent PNG would show
  // through, and printers do not like transparency.
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width, height),
    Paint()..color = background,
  );

  canvas.save();
  // Systems outside the band must not leak into it even when the recorder is
  // replayed onto a larger surface.
  canvas.clipRect(Rect.fromLTWH(0, 0, width, height));
  canvas.translate(0, -topLogicalY);
  layout.painter.paint(canvas, Size(width, topLogicalY + height));
  canvas.restore();
}
