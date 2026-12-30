// Gene - Dec, 30, 2026: Durable store-and-forward offline POS outbox with secret stripping and quarantine.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/bir/persistence/eis_store_persistence.dart';

final RegExp _secretKeyPattern = RegExp(
  r'(token|secret|password|api[-_]?key|authorization)',
  caseSensitive: false,
);

dynamic _sanitizeValue(dynamic value) {
  if (value is Map) {
    final cleaned = <String, dynamic>{};
    value.forEach((key, val) {
      final keyStr = key.toString();
      if (_secretKeyPattern.hasMatch(keyStr)) return;
      cleaned[keyStr] = _sanitizeValue(val);
    });
    return cleaned;
  }
  if (value is List) {
    return value.map(_sanitizeValue).toList();
  }
  return value;
}

Map<String, dynamic> sanitizeOutboxPayload(Map<String, dynamic> payload) {
  final result = _sanitizeValue(payload);
  return result is Map<String, dynamic> ? result : <String, dynamic>{};
}

class OutboxMutationItem {
  final String id;
  final String workspaceId;
  final String taxpayerId;
  final String actionType;
  final String idempotencyKey;
  final Map<String, dynamic> payload;
  final String status;
  final int attempts;
  final String? lastError;
  final String createdAt;
  final String? nextAttemptAt;

  OutboxMutationItem({
    required this.id,
    required this.workspaceId,
    required this.taxpayerId,
    required this.actionType,
    required this.idempotencyKey,
    required Map<String, dynamic> payload,
    this.status = 'PENDING',
    this.attempts = 0,
    this.lastError,
    required this.createdAt,
    this.nextAttemptAt,
  }) : payload = sanitizeOutboxPayload(payload);

  factory OutboxMutationItem.fromJson(Map<String, dynamic> json) {
    return OutboxMutationItem(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? '',
      taxpayerId: json['taxpayerId']?.toString() ?? '',
      actionType: json['actionType']?.toString() ?? 'SUBMIT_INVOICE',
      idempotencyKey: json['idempotencyKey']?.toString() ?? '',
      payload: Map<String, dynamic>.from(
        (json['payload'] as Map?) ?? const <String, dynamic>{},
      ),
      status: json['status']?.toString() ?? 'PENDING',
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      lastError: json['lastError']?.toString(),
      createdAt:
          json['createdAt']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
      nextAttemptAt: json['nextAttemptAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'taxpayerId': taxpayerId,
        'actionType': actionType,
        'idempotencyKey': idempotencyKey,
        'payload': payload,
        'status': status,
        'attempts': attempts,
        'lastError': lastError,
        'createdAt': createdAt,
        'nextAttemptAt': nextAttemptAt,
      };

  OutboxMutationItem copyWith({
    String? id,
    String? workspaceId,
    String? taxpayerId,
    String? actionType,
    String? idempotencyKey,
    Map<String, dynamic>? payload,
    String? status,
    int? attempts,
    String? lastError,
    bool clearLastError = false,
    String? createdAt,
    String? nextAttemptAt,
    bool clearNextAttemptAt = false,
  }) {
    return OutboxMutationItem(
      id: id ?? this.id,
      workspaceId: workspaceId ?? this.workspaceId,
      taxpayerId: taxpayerId ?? this.taxpayerId,
      actionType: actionType ?? this.actionType,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      payload: payload ?? this.payload,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      createdAt: createdAt ?? this.createdAt,
      nextAttemptAt:
          clearNextAttemptAt ? null : (nextAttemptAt ?? this.nextAttemptAt),
    );
  }
}

class OfflineOutboxDrainSummary {
  final int attempted;
  final int synced;
  final int transientFailed;
  final int quarantined;

  const OfflineOutboxDrainSummary({
    required this.attempted,
    required this.synced,
    required this.transientFailed,
    required this.quarantined,
  });
}

class OfflinePosOutboxService {
  EisStorePersistence? _persistence;
  final List<OutboxMutationItem> _items = [];
  bool _draining = false;

  OfflinePosOutboxService({EisStorePersistence? persistence}) {
    _persistence = persistence;
    _loadFromPersistence();
  }

  bool get hasPersistence => _persistence != null;

  void attachPersistenceIfUnset(EisStorePersistence? persistence) {
    if (_persistence != null || persistence == null) return;
    _persistence = persistence;
    final existingBeforeAttach = List<OutboxMutationItem>.from(_items);
    _loadFromPersistence();
    if (existingBeforeAttach.isNotEmpty) {
      for (final item in existingBeforeAttach) {
        final dup = _items.any((e) => e.idempotencyKey == item.idempotencyKey);
        if (!dup) _items.add(item);
      }
      _saveToPersistence();
    }
  }

  static String computeDeterministicKey({
    required String workspaceId,
    required String taxpayerId,
    required String actionType,
    required String primaryRef,
  }) {
    final raw = '$workspaceId|$taxpayerId|$actionType|$primaryRef';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  static String _randomId() {
    final rng = Random.secure();
    final hex = List.generate(
      4,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join().toUpperCase();
    return 'OBX-$hex';
  }

  void _loadFromPersistence() {
    final raw = _persistence?.readSync();
    if (raw == null || raw.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      final List<dynamic> list;
      if (decoded is Map && decoded['items'] is List) {
        list = decoded['items'] as List<dynamic>;
      } else if (decoded is List) {
        list = decoded;
      } else {
        return;
      }
      _items
        ..clear()
        ..addAll(
          list
              .whereType<Map>()
              .map((m) => OutboxMutationItem.fromJson(Map<String, dynamic>.from(m))),
        );
    } catch (_) {
      // Ignore corrupt outbox snapshot instead of crashing startup.
    }
  }

  void _saveToPersistence() {
    final p = _persistence;
    if (p == null) return;
    p.writeSync(
      jsonEncode({
        'version': 1,
        'items': _items.map((e) => e.toJson()).toList(),
      }),
    );
  }

  OutboxMutationItem enqueue({
    required String workspaceId,
    required String taxpayerId,
    required String actionType,
    String? primaryRef,
    String? idempotencyKey,
    required Map<String, dynamic> payload,
  }) {
    final normalizedKey =
        (idempotencyKey != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(idempotencyKey))
            ? idempotencyKey
            : computeDeterministicKey(
                workspaceId: workspaceId,
                taxpayerId: taxpayerId,
                actionType: actionType,
                primaryRef: (primaryRef != null && primaryRef.isNotEmpty)
                    ? primaryRef
                    : (idempotencyKey ?? DateTime.now().microsecondsSinceEpoch.toString()),
              );

    for (final existing in _items) {
      if (existing.idempotencyKey == normalizedKey) {
        return existing;
      }
    }

    final item = OutboxMutationItem(
      id: _randomId(),
      workspaceId: workspaceId,
      taxpayerId: taxpayerId,
      actionType: actionType,
      idempotencyKey: normalizedKey,
      payload: payload,
      status: 'PENDING',
      attempts: 0,
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    _items.add(item);
    _saveToPersistence();
    return item;
  }

  List<OutboxMutationItem> listItems({String? workspaceId, String? status}) {
    final filtered = _items.where((item) {
      if (workspaceId != null &&
          workspaceId.isNotEmpty &&
          item.workspaceId != workspaceId) {
        return false;
      }
      if (status != null && status.isNotEmpty && item.status != status) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List.unmodifiable(filtered);
  }

  int pendingCount({String? workspaceId}) =>
      listItems(workspaceId: workspaceId, status: 'PENDING').length;

  int quarantinedCount({String? workspaceId}) =>
      listItems(workspaceId: workspaceId, status: 'QUARANTINED').length;

  void removeById(String id) {
    final before = _items.length;
    _items.removeWhere((item) => item.id == id);
    if (_items.length != before) {
      _saveToPersistence();
    }
  }

  void clearQuarantined({String? workspaceId}) {
    final before = _items.length;
    _items.removeWhere(
      (item) =>
          item.status == 'QUARANTINED' &&
          (workspaceId == null ||
              workspaceId.isEmpty ||
              item.workspaceId == workspaceId),
    );
    if (_items.length != before) {
      _saveToPersistence();
    }
  }

  void retryQuarantinedItem(String id) {
    final idx = _items.indexWhere((item) => item.id == id);
    if (idx == -1) return;
    _items[idx] = _items[idx].copyWith(
      status: 'PENDING',
      attempts: 0,
      clearLastError: true,
      clearNextAttemptAt: true,
    );
    _saveToPersistence();
  }

  static bool isTransientTransportError(Object error) {
    final typeName = error.runtimeType.toString();
    final msg = error.toString();
    final lower = msg.toLowerCase();

    // Deterministic validation, conflict, auth, or period lock errors never retry.
    const deterministicMarkers = [
      'period_locked',
      'dup001',
      'syn004',
      'val001',
      'http 400',
      'http 401',
      'http 403',
      'http 404',
      'http 409',
      'http 422',
      '(400)',
      '(401)',
      '(403)',
      '(404)',
      '(409)',
      '(422)',
      'status 400',
      'status 401',
      'status 403',
      'status 404',
      'status 409',
      'status 422',
    ];
    for (final marker in deterministicMarkers) {
      if (lower.contains(marker)) return false;
    }

    if (error is TimeoutException || error is http.ClientException) {
      return true;
    }
    if (typeName.contains('SocketException') ||
        typeName.contains('HandshakeException') ||
        typeName.contains('ClientException') ||
        typeName.contains('TimeoutException')) {
      return true;
    }

    const transientMarkers = [
      'failed host lookup',
      'connection refused',
      'network is unreachable',
      'xmlhttprequest error',
      'failed to fetch',
      'timed out',
      'http 502',
      'http 503',
      'http 504',
      '(502)',
      '(503)',
      '(504)',
      '502',
      '503',
      '504',
      'offline_simulated',
      'socketexception',
      'handshakeexception',
      'connection reset',
      'connection closed',
    ];
    for (final marker in transientMarkers) {
      if (lower.contains(marker)) return true;
    }
    return false;
  }

  Future<OfflineOutboxDrainSummary> drain({
    String? workspaceId,
    required Future<void> Function(OutboxMutationItem item) executor,
  }) async {
    if (_draining) {
      return const OfflineOutboxDrainSummary(
        attempted: 0,
        synced: 0,
        transientFailed: 0,
        quarantined: 0,
      );
    }
    _draining = true;
    var attempted = 0;
    var synced = 0;
    var transientFailed = 0;
    var quarantined = 0;

    try {
      final pendingSnapshot = listItems(
        workspaceId: workspaceId,
        status: 'PENDING',
      );
      for (final item in pendingSnapshot) {
        attempted++;
        try {
          await executor(item);
          _items.removeWhere((e) => e.id == item.id);
          synced++;
          _saveToPersistence();
        } catch (e) {
          final idx = _items.indexWhere((e) => e.id == item.id);
          if (idx == -1) continue;
          if (isTransientTransportError(e)) {
            _items[idx] = _items[idx].copyWith(
              status: 'PENDING',
              attempts: _items[idx].attempts + 1,
              lastError: e.toString(),
              nextAttemptAt: DateTime.now()
                  .toUtc()
                  .add(const Duration(seconds: 30))
                  .toIso8601String(),
            );
            transientFailed++;
          } else {
            _items[idx] = _items[idx].copyWith(
              status: 'QUARANTINED',
              attempts: _items[idx].attempts + 1,
              lastError: e.toString(),
              clearNextAttemptAt: true,
            );
            quarantined++;
          }
          _saveToPersistence();
        }
      }
      return OfflineOutboxDrainSummary(
        attempted: attempted,
        synced: synced,
        transientFailed: transientFailed,
        quarantined: quarantined,
      );
    } finally {
      _draining = false;
    }
  }
}
