// Gene - Dec, 4, 2026: cross-platform text file downloader for BIR .DAT, .CSV, and HTML exports

export 'file_downloader_stub.dart'
    if (dart.library.js_interop) 'file_downloader_web.dart'
    if (dart.library.io) 'file_downloader_io.dart';
