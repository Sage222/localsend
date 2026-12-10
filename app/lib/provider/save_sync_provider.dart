import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/model/save_sync_preset.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/save_sync_path.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

final _logger = Logger('SaveSync');

/// Saved Save Sync presets (folders + one target device each), persisted in
/// SharedPreferences. A preset survives app restarts and the target device
/// being offline: it is resolved by fingerprint at push time, and shown as
/// unavailable (never deleted) when it is not currently discovered.
final saveSyncProvider = ReduxProvider<SaveSyncService, List<SaveSyncPreset>>((ref) {
  return SaveSyncService(ref.read(persistenceProvider));
});

class SaveSyncService extends ReduxNotifier<List<SaveSyncPreset>> {
  final PersistenceService _persistence;

  SaveSyncService(this._persistence);

  @override
  List<SaveSyncPreset> init() => _persistence.getSaveSyncPresets();
}

/// Adds a new preset.
class AddSaveSyncPresetAction extends AsyncReduxAction<SaveSyncService, List<SaveSyncPreset>> {
  final SaveSyncPreset preset;

  AddSaveSyncPresetAction(this.preset);

  @override
  Future<List<SaveSyncPreset>> reduce() async {
    final updated = List<SaveSyncPreset>.unmodifiable([...state, preset]);
    await notifier._persistence.setSaveSyncPresets(updated);
    return updated;
  }
}

/// Replaces an existing preset (same id).
class UpdateSaveSyncPresetAction extends AsyncReduxAction<SaveSyncService, List<SaveSyncPreset>> {
  final SaveSyncPreset preset;

  UpdateSaveSyncPresetAction(this.preset);

  @override
  Future<List<SaveSyncPreset>> reduce() async {
    final index = state.indexWhere((e) => e.id == preset.id);
    if (index == -1) {
      return state;
    }
    final updated = List<SaveSyncPreset>.unmodifiable(
      <SaveSyncPreset>[...state]..replaceRange(index, index + 1, [preset]),
    );
    await notifier._persistence.setSaveSyncPresets(updated);
    return updated;
  }
}

/// Deletes a preset. The target device and folders are only forgotten here —
/// nothing is deleted on any device.
class RemoveSaveSyncPresetAction extends AsyncReduxAction<SaveSyncService, List<SaveSyncPreset>> {
  final String presetId;

  RemoveSaveSyncPresetAction(this.presetId);

  @override
  Future<List<SaveSyncPreset>> reduce() async {
    final updated = List<SaveSyncPreset>.unmodifiable(state.where((e) => e.id != presetId));
    await notifier._persistence.setSaveSyncPresets(updated);
    return updated;
  }
}

/// Pushes one saved preset: enumerates every saved folder recursively and
/// sends all files to the preset's target device in one normal LocalSend
/// session, reusing the existing protocol, checksum, progress page and
/// retry handling.
///
/// Target resolution: the live discovered device matching the preset's
/// fingerprint wins (fresh IP); otherwise the last known address saved in
/// the preset is dialled directly. If neither exists, the push is refused
/// with a message instead of failing silently.
///
/// Folder enumeration needs direct filesystem access, i.e. All Files Access
/// on the sender. A folder that cannot be listed is reported and the push
/// is aborted before anything is sent, so a half-pushed save folder cannot
/// happen silently.
class PushSaveSyncPresetAction extends AsyncGlobalAction {
  final SaveSyncPreset preset;

  PushSaveSyncPresetAction(this.preset);

  @override
  Future<void> reduce() async {
    final context = Routerino.context;

    final discovered = ref.read(nearbyDevicesProvider).allDevices.values;
    final discoveredTarget = preset.resolveTarget(discovered);
    // A discovered device found via WebRTC signalling has no IP to dial;
    // in that case the last known address is the better target.
    final Device? target = (discoveredTarget != null && discoveredTarget.ip != null) ? discoveredTarget : preset.fallbackTarget();
    if (target == null || target.ip == null) {
      _showMessage(context, 'Target device "${preset.targetAlias}" is not available — no saved address to try.');
      return;
    }
    if (discoveredTarget == null || discoveredTarget.ip == null) {
      _logger.info('Target ${preset.targetAlias} not discovered; trying last known address ${target.ip}:${target.port}');
    }

    final files = <CrossFile>[];
    final unreadable = <String>[];
    for (final folderPath in preset.folderPaths) {
      final directory = Directory(folderPath);
      if (!directory.existsSync()) {
        unreadable.add('$folderPath (not found)');
        continue;
      }
      try {
        await for (final entity in directory.list(recursive: true, followLinks: false)) {
          if (entity is! File) {
            continue;
          }
          final wireName = encodeSaveSyncFileName(entity.path);
          if (wireName == null) {
            continue;
          }
          final stat = entity.statSync();
          files.add(
            CrossFile(
              name: wireName,
              fileType: entity.path.guessFileType(),
              size: stat.size,
              thumbnail: null,
              asset: null,
              path: entity.path,
              bytes: null,
              lastModified: stat.modified.toIso8601String(),
              lastAccessed: stat.accessed.toIso8601String(),
            ),
          );
        }
      } catch (e) {
        _logger.warning('Could not list $folderPath', e);
        unreadable.add('$folderPath (${e.toString().split('\n').first})');
      }
    }

    if (unreadable.isNotEmpty) {
      _showMessage(
        context,
        'Could not read:\n${unreadable.join('\n')}\n\nGrant All Files Access and check the folder paths, then try again. Nothing was sent.',
      );
      return;
    }

    if (files.isEmpty) {
      _showMessage(context, 'Nothing to push — the saved folders contain no files. (Empty folders are not sent.)');
      return;
    }

    _logger.info('Pushing preset "${preset.name}": ${files.length} files to ${target.alias} (${target.ip})');
    await ref.notifier(sendProvider).startSession(
      target: target,
      files: files,
      background: false,
    );
  }

  void _showMessage(BuildContext context, String message) {
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
    );
  }
}

/// Whether the app has All Files Access (MANAGE_EXTERNAL_STORAGE) on
/// Android. Needed on the *sender* to list game save folders by path, and
/// on the *receiver* to write files back to those same paths.
Future<bool> hasAllFilesAccess() async {
  if (!Platform.isAndroid) {
    return true;
  }
  return await Permission.manageExternalStorage.isGranted;
}

/// Opens the system "All Files Access" screen for this app so the user can
/// grant it. `permission_handler` cannot grant it with a normal runtime
/// dialog on Android 11+.
Future<void> requestAllFilesAccess() async {
  if (!Platform.isAndroid) {
    return;
  }
  final status = await Permission.manageExternalStorage.request();
  if (!status.isGranted) {
    // Takes the user to the app's settings page, where "Allow access to
    // all files" can be switched on.
    await openAppSettings();
  }
}
