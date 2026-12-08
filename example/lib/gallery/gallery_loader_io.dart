import 'package:flutter/widgets.dart';

import 'gallery_builders.dart';

/// Whether [buildExample] can be called now.
bool get isLoaded => true;

/// Loads the pages; nothing to do outside the browser.
Future<void> load() async {}

/// The example page whose widget class is named [name].
Widget buildExample(String name) => buildExamplePage(name);
