import 'dart:convert';

import 'package:localsend_isolates/model/device.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// A saved "Save Sync" preset: a named set of folders to push to one target
/// device, repeatable in one tap.
///
/// This is deliberately a plain hand-written JSON model (no dart_mappable
/// codegen) so it does not need a `build_runner` run to stay in sync.
///
/// The target device is identified by its [targetFingerprint] — the stable
/// identity LocalSend already uses for favourites (the SHA-256 of the
/// device's TLS certificate). [targetIp]/[targetPort]/[targetHttps] are only
/// the *last known* address, used as a fallback when the device is not
/// currently discovered (e.g. its IP changed between scans); the live
/// discovered [Device] always wins when one is available.
class SaveSyncPreset {
  final String id;
  final String name;

  /// Absolute folder paths on *this* device, e.g.
  /// `/storage/emulated/0/Android/data/com.example.game/files/saves`.
  final List<String> folderPaths;

  final String targetFingerprint;
  final String targetAlias;
  final String? targetIp;
  final int targetPort;
  final bool targetHttps;

  const SaveSyncPreset({
    required this.id,
    required this.name,
    required this.folderPaths,
    required this.targetFingerprint,
    required this.targetAlias,
    required this.targetIp,
    required this.targetPort,
    required this.targetHttps,
  });

  factory SaveSyncPreset.create({
    required String name,
    required List<String> folderPaths,
    required Device target,
  }) {
    return SaveSyncPreset(
      id: _uuid.v4(),
      name: name,
      folderPaths: List.unmodifiable(folderPaths),
      targetFingerprint: target.fingerprint,
      targetAlias: target.alias,
      targetIp: target.ip,
      targetPort: target.port,
      targetHttps: target.https,
    );
  }

  SaveSyncPreset copyWith({
    String? name,
    List<String>? folderPaths,
    String? targetFingerprint,
    String? targetAlias,
    String? targetIp,
    int? targetPort,
    bool? targetHttps,
  }) {
    return SaveSyncPreset(
      id: id,
      name: name ?? this.name,
      folderPaths: folderPaths ?? this.folderPaths,
      targetFingerprint: targetFingerprint ?? this.targetFingerprint,
      targetAlias: targetAlias ?? this.targetAlias,
      targetIp: targetIp ?? this.targetIp,
      targetPort: targetPort ?? this.targetPort,
      targetHttps: targetHttps ?? this.targetHttps,
    );
  }

  /// The discovered device matching this preset, if it is currently online.
  /// `null` means "saved but unavailable" — the preset is kept, never
  /// deleted, and a push falls back to the last known address.
  Device? resolveTarget(Iterable<Device> discoveredDevices) {
    for (final device in discoveredDevices) {
      if (device.fingerprint == targetFingerprint) {
        return device;
      }
    }
    return null;
  }

  /// A [Device] built from the last known address, for pushing when the
  /// target was not discovered in this scan. The send session will report
  /// it as unreachable if the address is stale; the fingerprint pinning in
  /// the HTTP client still prevents the files going to the wrong device.
  Device? fallbackTarget() {
    final ip = targetIp;
    if (ip == null || ip.isEmpty) {
      return null;
    }
    return Device(
      signalingId: null,
      ip: ip,
      version: '',
      port: targetPort,
      https: targetHttps,
      fingerprint: targetFingerprint,
      alias: targetAlias,
      deviceModel: null,
      deviceType: DeviceType.mobile,
      download: false,
      channels: [
        HttpChannel(host: ip, port: targetPort, https: targetHttps),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'folderPaths': folderPaths,
    'targetFingerprint': targetFingerprint,
    'targetAlias': targetAlias,
    'targetIp': targetIp,
    'targetPort': targetPort,
    'targetHttps': targetHttps,
  };

  factory SaveSyncPreset.fromJson(Map<String, dynamic> json) {
    return SaveSyncPreset(
      id: json['id'] as String? ?? _uuid.v4(),
      name: json['name'] as String? ?? 'Save Sync',
      folderPaths: (json['folderPaths'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      targetFingerprint: json['targetFingerprint'] as String? ?? '',
      targetAlias: json['targetAlias'] as String? ?? '',
      targetIp: json['targetIp'] as String?,
      targetPort: (json['targetPort'] as num?)?.toInt() ?? 53317,
      targetHttps: json['targetHttps'] as bool? ?? true,
    );
  }

  static List<SaveSyncPreset> listFromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return decoded.whereType<Map<String, dynamic>>().map(SaveSyncPreset.fromJson).toList();
    } catch (_) {
      return const [];
    }
  }

  static String listToJsonString(List<SaveSyncPreset> presets) {
    return jsonEncode(presets.map((p) => p.toJson()).toList());
  }
}
