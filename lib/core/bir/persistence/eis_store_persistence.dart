// Gene - Nov, 20, 2026: Web-safe persistence abstraction for embedded BIR EIS/CAS local storage.

// export 'eis_store_persistence_stub.dart'
//     if (dart.library.io) 'eis_store_persistence_io.dart';
// Gene - Dec, 30, 2026: wire web localStorage persistence under js_interop
export 'eis_store_persistence_stub.dart'
    if (dart.library.js_interop) 'eis_store_persistence_web.dart'
    if (dart.library.io) 'eis_store_persistence_io.dart';

abstract class EisStorePersistence {
  String? readSync();
  void writeSync(String jsonContent);
}

// Gene - Dec, 30, 2026: two-slot chunked KV persistence so failed writes keep the prior slot intact
class TwoSlotChunkedKvPersistence implements EisStorePersistence {
  final String namespace;
  final int chunkSize;
  final String? Function(String key) getItem;
  final void Function(String key, String value) setItem;
  final void Function(String key) removeItem;

  TwoSlotChunkedKvPersistence({
    required this.namespace,
    this.chunkSize = 512 * 1024,
    required this.getItem,
    required this.setItem,
    required this.removeItem,
  }) {
    if (chunkSize <= 0) {
      throw ArgumentError.value(chunkSize, 'chunkSize', 'must be > 0');
    }
  }

  String get _activeSlotKey => '$namespace:active_slot';
  String _countKey(String slot) => '$namespace:$slot:count';
  String _chunkKey(String slot, int index) => '$namespace:$slot:chunk_$index';

  @override
  String? readSync() {
    final activeSlot = getItem(_activeSlotKey);
    if (activeSlot == null || (activeSlot != 'A' && activeSlot != 'B')) {
      return null;
    }

    final count = int.tryParse(getItem(_countKey(activeSlot)) ?? '');
    if (count == null || count <= 0) return null;

    final buf = StringBuffer();
    for (var i = 0; i < count; i++) {
      final chunk = getItem(_chunkKey(activeSlot, i));
      if (chunk == null) return null;
      buf.write(chunk);
    }
    return buf.toString();
  }

  @override
  void writeSync(String jsonContent) {
    final currentRaw = getItem(_activeSlotKey);
    final current = (currentRaw == 'A' || currentRaw == 'B') ? currentRaw : null;
    final targetSlot = current == 'A' ? 'B' : 'A';
    final oldTargetCount = int.tryParse(getItem(_countKey(targetSlot)) ?? '') ?? 0;
    final oldCurrentCount =
        current == null ? 0 : (int.tryParse(getItem(_countKey(current)) ?? '') ?? 0);

    final chunkCount =
        jsonContent.isEmpty ? 1 : (jsonContent.length / chunkSize).ceil();

    for (var i = 0; i < chunkCount; i++) {
      final start = i * chunkSize;
      final end = (start + chunkSize) > jsonContent.length
          ? jsonContent.length
          : (start + chunkSize);
      setItem(_chunkKey(targetSlot, i), jsonContent.substring(start, end));
    }
    setItem(_countKey(targetSlot), '$chunkCount');

    // Flip active pointer only after every chunk and count key is saved.
    setItem(_activeSlotKey, targetSlot);

    // Drop stale chunks left in targetSlot from any larger prior write.
    for (var i = chunkCount; i < oldTargetCount; i++) {
      removeItem(_chunkKey(targetSlot, i));
    }
    var extra = oldTargetCount > chunkCount ? oldTargetCount : chunkCount;
    while (getItem(_chunkKey(targetSlot, extra)) != null) {
      removeItem(_chunkKey(targetSlot, extra));
      extra++;
    }

    // Free old active slot chunks now that targetSlot is committed.
    if (current != null) {
      for (var i = 0; i < oldCurrentCount; i++) {
        removeItem(_chunkKey(current, i));
      }
      var oldExtra = oldCurrentCount;
      while (getItem(_chunkKey(current, oldExtra)) != null) {
        removeItem(_chunkKey(current, oldExtra));
        oldExtra++;
      }
      removeItem(_countKey(current));
    }
  }
}
