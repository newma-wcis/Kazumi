import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/file_system.dart';
import 'package:macos_secure_bookmarks/macos_secure_bookmarks.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

class UpdateDirectoryException implements Exception {
  const UpdateDirectoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Resolves the default directory for downloaded update packages.
Future<String> getDefaultUpdateDirectory({
  Future<Directory> Function()? temporaryDirectory,
}) async {
  return (await (temporaryDirectory ?? getTemporaryDirectory)()).path;
}

/// Owns where in-app update packages are saved.
///
/// Defaults to the system temporary directory and allows picking a custom
/// writable folder on Windows and macOS (persisted with a security-scoped
/// bookmark on macOS).
class UpdateDirectoryService {
  static final UpdateDirectoryService _instance =
      UpdateDirectoryService._internal();
  factory UpdateDirectoryService() => _instance;

  UpdateDirectoryService._internal()
    : _supportsCustomDirectoryOverride = null,
      _isMacOSOverride = null,
      _readDirectory = null,
      _writeDirectory = null,
      _readBookmark = null,
      _writeBookmark = null,
      _defaultDirectory = null,
      _pickDirectory = null,
      _ensureWritable = null,
      _createBookmark = null,
      _resolveBookmark = null,
      _startAccessingResource = null;

  @visibleForTesting
  UpdateDirectoryService.forTesting({
    bool? supportsCustomDirectory,
    bool? isMacOS,
    String Function()? readDirectory,
    Future<void> Function(String)? writeDirectory,
    String Function()? readBookmark,
    Future<void> Function(String)? writeBookmark,
    Future<String> Function()? defaultDirectory,
    Future<String?> Function(String? initialDirectory)? pickDirectory,
    Future<void> Function(String directory)? ensureWritable,
    Future<String> Function(String directory)? createBookmark,
    Future<FileSystemEntity> Function(String bookmark)? resolveBookmark,
    Future<bool> Function(FileSystemEntity entity)? startAccessingResource,
  }) : _supportsCustomDirectoryOverride = supportsCustomDirectory,
       _isMacOSOverride = isMacOS,
       _readDirectory = readDirectory,
       _writeDirectory = writeDirectory,
       _readBookmark = readBookmark,
       _writeBookmark = writeBookmark,
       _defaultDirectory = defaultDirectory,
       _pickDirectory = pickDirectory,
       _ensureWritable = ensureWritable,
       _createBookmark = createBookmark,
       _resolveBookmark = resolveBookmark,
       _startAccessingResource = startAccessingResource;

  final bool? _supportsCustomDirectoryOverride;
  final bool? _isMacOSOverride;
  final String Function()? _readDirectory;
  final Future<void> Function(String)? _writeDirectory;
  final String Function()? _readBookmark;
  final Future<void> Function(String)? _writeBookmark;
  final Future<String> Function()? _defaultDirectory;
  final Future<String?> Function(String? initialDirectory)? _pickDirectory;
  final Future<void> Function(String directory)? _ensureWritable;
  final Future<String> Function(String directory)? _createBookmark;
  final Future<FileSystemEntity> Function(String bookmark)? _resolveBookmark;
  final Future<bool> Function(FileSystemEntity entity)? _startAccessingResource;

  SecureBookmarks? _bookmarks;
  bool _accessLost = false;

  SecureBookmarks get _secureBookmarks => _bookmarks ??= SecureBookmarks();

  bool get _isMacOS => _isMacOSOverride ?? Platform.isMacOS;

  bool get supportsCustomDirectory =>
      _supportsCustomDirectoryOverride ??
      (Platform.isWindows || Platform.isMacOS);

  /// Empty while the default directory is in use.
  String get customDirectory {
    if (!supportsCustomDirectory) return '';
    final value = _readDirectory != null
        ? _readDirectory()
        : GStorage.getSetting(SettingsKeys.updateDownloadDirectory);
    return value.trim();
  }

  Future<String> getDefaultDirectory() =>
      _defaultDirectory?.call() ?? getDefaultUpdateDirectory();

  /// Restores sandbox access to the custom directory on macOS before any
  /// update download writes to it.
  Future<void> restoreAccess() async {
    final directory = customDirectory;
    if (!_isMacOS || directory.isEmpty) return;
    try {
      final bookmark = _readBookmark != null
          ? _readBookmark()
          : GStorage.getSetting(SettingsKeys.updateDownloadDirectoryBookmark);
      final restored = _resolveBookmark != null
          ? await _resolveBookmark(bookmark)
          : await _secureBookmarks.resolveBookmark(
              bookmark,
              isDirectory: true,
            );
      _accessLost = _startAccessingResource != null
          ? !await _startAccessingResource(restored)
          : !await _secureBookmarks.startAccessingSecurityScopedResource(
              restored,
            );
      // The bookmark follows the directory when the user moves it.
      if (!_accessLost && !path.equals(restored.path, directory)) {
        await _saveDirectory(restored.path);
      }
    } catch (e) {
      _accessLost = true;
      KazumiLogger().e(
        'UpdateDirectoryService: failed to restore access to $directory',
        error: e,
      );
    }
  }

  /// Target directory for downloaded update packages.
  ///
  /// A custom directory whose access could not be restored fails instead of
  /// silently redirecting updates elsewhere.
  Future<String> getUpdateDirectory() async {
    final directory = customDirectory;
    if (directory.isEmpty) return getDefaultDirectory();
    if (_accessLost) {
      throw const UpdateDirectoryException(
        '更新保存位置访问权限已失效，请在更新设置中重新选择该目录',
      );
    }
    return directory;
  }

  /// Returns null when the user cancels. The directory is saved only after
  /// it proves writable and its access is persisted.
  Future<String?> selectDirectory() async {
    if (!supportsCustomDirectory) {
      throw const UpdateDirectoryException('当前平台不支持手动选择更新保存位置');
    }
    final current = customDirectory.isEmpty
        ? await getDefaultDirectory()
        : customDirectory;
    final initialDirectory =
        await Directory(current).exists() ? current : null;
    final selected = _pickDirectory != null
        ? await _pickDirectory(initialDirectory)
        : await FilePicker.platform.getDirectoryPath(
            dialogTitle: '选择更新保存位置',
            initialDirectory: initialDirectory,
          );
    if (selected == null || selected.isEmpty) return null;
    await (_ensureWritable ?? ensureDirectoryWritable)(selected);
    await _persistAccess(selected);
    await _saveDirectory(selected);
    _accessLost = false;
    return selected;
  }

  Future<void> resetDirectory() async {
    await _saveBookmark('');
    await _saveDirectory('');
    _accessLost = false;
  }

  Future<void> _saveDirectory(String value) async {
    if (_writeDirectory != null) {
      await _writeDirectory(value);
      return;
    }
    await GStorage.putSetting(SettingsKeys.updateDownloadDirectory, value);
  }

  Future<void> _saveBookmark(String value) async {
    if (_writeBookmark != null) {
      await _writeBookmark(value);
      return;
    }
    await GStorage.putSetting(
      SettingsKeys.updateDownloadDirectoryBookmark,
      value,
    );
  }

  Future<void> _persistAccess(String directory) async {
    if (!_isMacOS) return;
    final String bookmark;
    try {
      bookmark = _createBookmark != null
          ? await _createBookmark(directory)
          : await _secureBookmarks.bookmark(Directory(directory));
    } catch (e) {
      KazumiLogger().e(
        'UpdateDirectoryService: failed to bookmark $directory',
        error: e,
      );
      throw const UpdateDirectoryException('无法获得该目录的持久访问权限，请更换目录');
    }
    await _saveBookmark(bookmark);
  }
}
