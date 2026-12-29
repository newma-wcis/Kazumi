import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/update/update_directory_service.dart';

class UpdateDirectoryTile extends StatefulWidget {
  const UpdateDirectoryTile({
    super.key,
    this.maxDescriptionLines,
    this.loadingIndicatorSize = 24,
  });

  final int? maxDescriptionLines;
  final double loadingIndicatorSize;

  @override
  State<UpdateDirectoryTile> createState() => _UpdateDirectoryTileState();
}

class _UpdateDirectoryTileState extends State<UpdateDirectoryTile> {
  final _directoryService = UpdateDirectoryService();
  late final _settingsChanges = GStorage.watchSettings([
    SettingsKeys.updateDownloadDirectory,
  ]);
  String _defaultDirectory = '';
  bool _isSelectingDirectory = false;

  @override
  void initState() {
    super.initState();
    _loadDefaultDirectory();
  }

  Future<void> _loadDefaultDirectory() async {
    final directory = await _directoryService.getDefaultDirectory();
    if (!mounted) return;
    setState(() {
      _defaultDirectory = directory;
    });
  }

  Future<void> _selectDirectory() async {
    if (_isSelectingDirectory) return;

    setState(() => _isSelectingDirectory = true);
    try {
      final selectedPath = await _directoryService.selectDirectory();
      if (selectedPath == null) return;
      KazumiDialog.showToast(message: '更新保存位置已更新');
    } on UpdateDirectoryException catch (e) {
      KazumiDialog.showToast(message: e.message);
    } on FileSystemException catch (e) {
      KazumiDialog.showToast(message: '无法写入该目录: ${e.message}');
    } catch (e) {
      KazumiDialog.showToast(message: '选择更新保存位置失败: $e');
    } finally {
      if (mounted) {
        setState(() => _isSelectingDirectory = false);
      }
    }
  }

  Future<void> _resetDirectory() async {
    await _directoryService.resetDirectory();
    KazumiDialog.showToast(message: '已恢复默认保存位置');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<void>(
      stream: _settingsChanges,
      builder: (context, _) {
        final customDirectory = _directoryService.customDirectory;
        final hasCustomDirectory = customDirectory.isNotEmpty;
        final effectiveDirectory =
            hasCustomDirectory ? customDirectory : _defaultDirectory;
        return SettingsTile(
          title: const Text('保存位置'),
          description: Text(
            effectiveDirectory.isEmpty ? '正在读取默认位置…' : effectiveDirectory,
            maxLines: widget.maxDescriptionLines,
            overflow: widget.maxDescriptionLines == null
                ? null
                : TextOverflow.ellipsis,
          ),
          trailing: _isSelectingDirectory
              ? LoadingIndicator(size: widget.loadingIndicatorSize)
              : hasCustomDirectory
                  ? IconButton(
                      tooltip: '恢复默认',
                      icon: const Icon(Icons.restore_rounded),
                      onPressed: _resetDirectory,
                    )
                  : const Icon(Icons.chevron_right_rounded),
          onPressed: (_) => _selectDirectory(),
        );
      },
    );
  }
}
