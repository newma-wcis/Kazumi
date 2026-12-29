import 'package:flutter/material.dart';

import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/settings/update_directory_tile.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/update/update_directory_service.dart';

class UpdateSettingsPage extends StatefulWidget {
  const UpdateSettingsPage({super.key});

  @override
  State<UpdateSettingsPage> createState() => _UpdateSettingsPageState();
}

class _UpdateSettingsPageState extends State<UpdateSettingsPage> {
  final _directoryService = UpdateDirectoryService();
  bool _autoUpdate = GStorage.getSetting(SettingsKeys.autoUpdate);
  bool _pluginUpdate =
      GStorage.getSetting(SettingsKeys.checkPluginUpdateOnStartup);

  @override
  Widget build(BuildContext context) =>
      SettingsListPage(title: '更新', sections: [
        SettingsSection(
          tiles: [
            SettingsTile.switchTile(
              title: const Text('启动时检查应用更新'),
              initialValue: _autoUpdate,
              onToggle: (value) {
                setState(() => _autoUpdate = value ?? !_autoUpdate);
                GStorage.putSetting(SettingsKeys.autoUpdate, _autoUpdate);
              },
            ),
            SettingsTile.switchTile(
              title: const Text('启动时检查规则更新'),
              initialValue: _pluginUpdate,
              onToggle: (value) {
                setState(() => _pluginUpdate = value ?? !_pluginUpdate);
                GStorage.putSetting(
                  SettingsKeys.checkPluginUpdateOnStartup,
                  _pluginUpdate,
                );
              },
            ),
          ],
        ),
        if (_directoryService.supportsCustomDirectory)
          const SettingsSection(
            title: Text('更新包'),
            tiles: [
              UpdateDirectoryTile(),
            ],
            bottomInfo: Text('应用内下载的更新安装包将保存到此目录'),
          ),
      ]);
}
