// Loads the example pages for the gallery: a deferred library on the web, so
// the playground's first download does not carry 35 pages it may never show;
// a plain import elsewhere, where deferred loading saves nothing (and the
// Dart VM would make every test wait on it).
export 'gallery_loader_io.dart'
    if (dart.library.js_interop) 'gallery_loader_web.dart';
