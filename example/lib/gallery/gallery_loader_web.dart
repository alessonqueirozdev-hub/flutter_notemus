import 'package:flutter/widgets.dart';

import 'gallery_builders.dart' deferred as builders;

bool _loaded = false;

/// Whether [buildExample] can be called now.
bool get isLoaded => _loaded;

/// Fetches the pages (once).
Future<void> load() =>
    _loading ??= builders.loadLibrary().then((_) => _loaded = true);
Future<bool>? _loading;

/// The example page whose widget class is named [name].
Widget buildExample(String name) => builders.buildExamplePage(name);
