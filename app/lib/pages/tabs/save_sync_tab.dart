import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/model/persistence/favorite_device.dart';
import 'package:localsend_app/model/save_sync_preset.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/save_sync_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/native/pick_directory_path.dart';
import 'package:localsend_app/util/save_sync_path.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

// Save Sync strings are hardcoded English (not slang/i18n): adding slang
// keys needs the slang codegen run, and this feature is Android-only and
// experimental. See SAVE_SYNC.md.

/// "Save Sync": one-way manual folder push for game saves (Android only).
///
/// A preset is a name + a list of folders + one target device, saved
/// permanently. Tapping Push sends every file in those folders to the same
/// absolute path on the target, overwriting existing files. Nothing is
/// pulled back and nothing runs automatically.
class SaveSyncTab extends StatefulWidget {
  const SaveSyncTab();

  @override
  State<SaveSyncTab> createState() => _SaveSyncTabState();
}

class _SaveSyncTabState extends State<SaveSyncTab> {
  bool? _allFilesAccess;

  @override
  void initState() {
    super.initState();
    _refreshAllFilesAccess();
  }

  Future<void> _refreshAllFilesAccess() async {
    final granted = await hasAllFilesAccess();
    if (mounted) {
      setState(() => _allFilesAccess = granted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final presets = context.watch(saveSyncProvider);
    final nearbyDevices = context.watch(nearbyDevicesProvider.select((s) => s.allDevices.values));
    final allowFolderPush = context.watch(settingsProvider.select((s) => s.saveSyncAllowFolderPush));

    if (!Platform.isAndroid) {
      return const ResponsiveListView(
        children: [
          SizedBox(height: 20),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 15),
            child: Text(
              'Save Sync is Android-only. Folder pushes write game save files to the same path on another Android device.',
            ),
          ),
        ],
      );
    }

    return ResponsiveListView(
      padding: EdgeInsets.zero,
      children: [
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Text('Save Sync', style: Theme.of(context).textTheme.titleMedium),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 15, vertical: 8),
          child: Text(
            'Push game save folders to another Android device. Files land in the same folder on the target and overwrite what is already there. One-way only — nothing comes back, and nothing is deleted on the target.',
          ),
        ),
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
          child: SwitchListTile(
            title: const Text('Allow folder pushes to this device'),
            subtitle: const Text(
              'Required on the receiving device. Anyone on your network who knows this device can overwrite files in any folder when this is on — only enable it on devices you trust.',
            ),
            value: allowFolderPush,
            onChanged: (value) async {
              await context.ref.notifier(settingsProvider).setSaveSyncAllowFolderPush(value);
            },
          ),
        ),
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
          child: ListTile(
            title: const Text('All Files Access'),
            subtitle: Text(
              _allFilesAccess == null
                  ? 'Checking…'
                  : _allFilesAccess!
                      ? 'Granted — this device can read and write game save folders.'
                      : 'Not granted — needed to read save folders on this device and to write them on the target. Tap to open the system settings.',
            ),
            trailing: _allFilesAccess == true ? const Icon(Icons.check_circle, color: Colors.green) : const Icon(Icons.warning_amber),
            onTap: () async {
              await requestAllFilesAccess();
              await _refreshAllFilesAccess();
            },
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Row(
            children: [
              Text('Push presets', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: () => _openPresetEditor(context, null),
                icon: const Icon(Icons.add),
                label: const Text('New preset'),
              ),
            ],
          ),
        ),
        if (presets.isEmpty)
          const Padding(
            padding: EdgeInsets.all(15),
            child: Text(
              'No presets yet. Create one: pick the save folders (e.g. /storage/emulated/0/Android/data/com.example.game/files) and the device to push them to. You can then push again in one tap, any time.',
            ),
          ),
        ...presets.map((preset) {
          final onlineDevice = preset.resolveTarget(nearbyDevices);
          final isOnline = onlineDevice != null && onlineDevice.ip != null;
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(preset.name, style: Theme.of(context).textTheme.titleMedium),
                      ),
                      Chip(
                        label: Text(isOnline ? 'Online' : 'Offline'),
                        backgroundColor: isOnline ? Colors.green.withOpacity(0.2) : Colors.grey.withOpacity(0.2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Target: ${preset.targetAlias}${isOnline ? '' : ' — saved, not currently discovered; push will try its last known address (${preset.targetIp ?? 'unknown'})'}',
                  ),
                  const SizedBox(height: 4),
                  ...preset.folderPaths.map((path) => Text('• $path', style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => _openPresetEditor(context, preset),
                        child: const Text('Edit'),
                      ),
                      IconButton(
                        tooltip: 'Delete preset',
                        icon: const Icon(Icons.delete),
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (context) => AlertDialog(
                              title: const Text('Delete preset?'),
                              content: Text('Delete "${preset.name}"? This only forgets the preset — nothing is deleted on any device.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
                                TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Delete')),
                              ],
                            ),
                          );
                          if (confirm == true && context.mounted) {
                            await context.ref.redux(saveSyncProvider).dispatchAsync(RemoveSaveSyncPresetAction(preset.id));
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: preset.folderPaths.isEmpty
                            ? null
                            : () async {
                                await context.global.dispatchAsync(PushSaveSyncPresetAction(preset));
                              },
                        icon: const Icon(Icons.upload),
                        label: const Text('Push now'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
        const SizedBox(height: 30),
      ],
    );
  }

  Future<void> _openPresetEditor(BuildContext context, SaveSyncPreset? existing) async {
    final ref = context.ref;
    final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices.values.toList();
    final favorites = ref.read(favoritesProvider);

    // Devices that can be picked as a target: currently discovered devices
    // first, then favourites that are offline (their last known address is
    // stored in the preset and tried at push time).
    final candidates = <Device>[
      ...nearbyDevices,
      ...favorites
          .where((f) => nearbyDevices.every((d) => d.fingerprint != f.fingerprint))
          .map(_deviceFromFavorite),
    ];

    final nameController = TextEditingController(text: existing?.name ?? '');
    final manualPathController = TextEditingController();
    final folders = <String>[...?existing?.folderPaths];
    Device? selectedTarget;
    if (existing != null) {
      for (final candidate in candidates) {
        if (candidate.fingerprint == existing.targetFingerprint) {
          selectedTarget = candidate;
          break;
        }
      }
      selectedTarget ??= SaveSyncPreset(
        id: existing.id,
        name: existing.name,
        folderPaths: existing.folderPaths,
        targetFingerprint: existing.targetFingerprint,
        targetAlias: existing.targetAlias,
        targetIp: existing.targetIp,
        targetPort: existing.targetPort,
        targetHttps: existing.targetHttps,
      ).fallbackTarget();
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              title: Text(existing == null ? 'New push preset' : 'Edit preset'),
              content: SingleChildScrollView(
                child: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: nameController,
                        decoration: const InputDecoration(labelText: 'Preset name (e.g. Game X saves)'),
                      ),
                      const SizedBox(height: 16),
                      const Text('Folders', style: TextStyle(fontWeight: FontWeight.bold)),
                      ...folders.map(
                        (folder) => Row(
                          children: [
                            Expanded(child: Text(folder, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
                            IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () => setDialogState(() => folders.remove(folder)),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: manualPathController,
                              decoration: const InputDecoration(
                                labelText: 'Folder path',
                                hintText: '/storage/emulated/0/Android/data/…',
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Add typed path',
                            icon: const Icon(Icons.add),
                            onPressed: () {
                              final path = manualPathController.text.trim();
                              if (path.isNotEmpty && !folders.contains(path)) {
                                setDialogState(() {
                                  folders.add(path);
                                  manualPathController.clear();
                                });
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await pickDirectoryPath();
                          if (picked == null) {
                            return;
                          }
                          // On Android the picker returns a SAF tree URI;
                          // convert it to a filesystem path. If it cannot be
                          // mapped, the user can type the path instead.
                          final path = picked.startsWith('content://') ? treeUriToFilesystemPath(picked) : picked;
                          if (path == null) {
                            if (dialogContext.mounted) {
                              ScaffoldMessenger.of(dialogContext).showSnackBar(
                                const SnackBar(
                                  content: Text('Could not map that folder to a path — type the folder path in instead.'),
                                ),
                              );
                            }
                            return;
                          }
                          if (!folders.contains(path)) {
                            setDialogState(() => folders.add(path));
                          }
                        },
                        icon: const Icon(Icons.folder_open),
                        label: const Text('Pick folder…'),
                      ),
                      const Text(
                        'Tip: the system picker cannot open Android/data on Android 11+. For those saves, type the full path above and grant All Files Access.',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 16),
                      const Text('Target device', style: TextStyle(fontWeight: FontWeight.bold)),
                      if (candidates.isEmpty)
                        const Text('No devices found — make sure the target is on the same network with LocalSend open, then try again.')
                      else
                        ...candidates.map(
                          (device) => RadioListTile<Device>(
                            title: Text(device.alias),
                            subtitle: Text(device.ip ?? 'no address yet'),
                            value: device,
                            groupValue: selectedTarget,
                            onChanged: (value) => setDialogState(() => selectedTarget = value),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty || folders.isEmpty || selectedTarget == null) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        const SnackBar(content: Text('Give the preset a name, add at least one folder, and pick a target device.')),
                      );
                      return;
                    }
                    final target = selectedTarget!;
                    final preset = existing == null
                        ? SaveSyncPreset.create(name: name, folderPaths: folders, target: target)
                        : existing.copyWith(name: name, folderPaths: folders, targetFingerprint: target.fingerprint, targetAlias: target.alias, targetIp: target.ip, targetPort: target.port, targetHttps: target.https);
                    if (existing == null) {
                      await ref.redux(saveSyncProvider).dispatchAsync(AddSaveSyncPresetAction(preset));
                    } else {
                      await ref.redux(saveSyncProvider).dispatchAsync(UpdateSaveSyncPresetAction(preset));
                    }
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop(true);
                    }
                  },
                  child: const Text('Save preset'),
                ),
              ],
            );
          },
        );
      },
    );
    if (saved == true) {
      _refreshAllFilesAccess();
    }
  }
}

Device _deviceFromFavorite(FavoriteDevice favorite) {
  return Device(
    signalingId: null,
    ip: favorite.ip,
    version: '',
    port: favorite.port,
    https: true,
    fingerprint: favorite.fingerprint,
    alias: favorite.alias,
    deviceModel: null,
    deviceType: DeviceType.mobile,
    download: false,
    channels: [
      HttpChannel(host: favorite.ip, port: favorite.port, https: true),
    ],
  );
}
