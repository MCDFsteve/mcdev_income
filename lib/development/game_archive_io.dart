import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'development_storage.dart';
import 'download_io.dart';
import 'platform/host_files_io.dart';

const int defaultMaxArchiveEntries = 250000;
const int defaultMaxArchiveFileBytes = 4 * 1024 * 1024 * 1024;
const int defaultMaxArchiveTotalBytes = 24 * 1024 * 1024 * 1024;

const int modMaxArchiveEntries = 20000;
const int modMaxArchiveFileBytes = 512 * 1024 * 1024;
const int modMaxArchiveTotalBytes = 2 * 1024 * 1024 * 1024;

class _BoundedOutputStream extends OutputStream {
  _BoundedOutputStream(
    this._inner, {
    required this.maxFileBytes,
    required this.maxTotalBytes,
    required int Function() getTotalWritten,
    required void Function(int) addTotalWritten,
    this.control,
  }) : _getTotalWritten = getTotalWritten,
       _addTotalWritten = addTotalWritten,
       super(byteOrder: _inner.byteOrder);

  final OutputStream _inner;
  final int maxFileBytes;
  final int maxTotalBytes;
  final int Function() _getTotalWritten;
  final void Function(int) _addTotalWritten;
  final DownloadControl? control;
  int _fileWritten = 0;

  void _consume(int count) {
    if (count <= 0) return;
    control?.check();
    if (count > maxFileBytes - _fileWritten) {
      throw const DevelopmentStorageException('归档包含超大单文件，未安装。');
    }
    if (count > maxTotalBytes - _getTotalWritten()) {
      throw const DevelopmentStorageException('归档解压后总大小超出限制，未安装。');
    }
    _fileWritten += count;
    _addTotalWritten(count);
  }

  @override
  int get length => _inner.length;

  @override
  bool get isOpen => _inner.isOpen;

  @override
  void open() => _inner.open();

  @override
  Future<void> close() => _inner.close();

  @override
  void closeSync() => _inner.closeSync();

  @override
  void clear() => _inner.clear();

  @override
  void flush() => _inner.flush();

  @override
  void writeByte(int value) {
    _consume(1);
    _inner.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    _consume(count);
    _inner.writeBytes(bytes, length: count);
  }

  @override
  void writeStream(InputStream stream) {
    var remaining = stream.length;
    const chunkSize = 64 * 1024;
    while (remaining > 0) {
      final step = remaining > chunkSize ? chunkSize : remaining;
      final chunk = stream.readBytes(step).toUint8List();
      writeBytes(chunk);
      remaining -= step;
    }
  }

  @override
  Uint8List subset(int start, [int? end]) => _inner.subset(start, end);
}

String safeArchivePath(String name) {
  final value = name.replaceAll('\\', '/');
  if (value.isEmpty ||
      value.startsWith('/') ||
      RegExp(r'^[A-Za-z]:').hasMatch(value) ||
      value.split('/').contains('..') ||
      value.contains('\u0000') ||
      value
          .split('/')
          .any(
            (segment) =>
                RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(segment) ||
                (segment != '.' &&
                    (segment.endsWith('.') || segment.endsWith(' '))) ||
                RegExp(
                  r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
                  caseSensitive: false,
                ).hasMatch(segment),
          )) {
    throw const DevelopmentStorageException('归档包含越界路径，未安装。');
  }
  return p.posix.normalize(value);
}

Future<void> extractZipSafe(
  Archive archive,
  String target, {
  DownloadControl? control,
  String? sourceRoot,
  void Function(StorageMigrationProgress)? onProgress,
  int maxEntries = defaultMaxArchiveEntries,
  int maxFileBytes = defaultMaxArchiveFileBytes,
  int maxTotalBytes = defaultMaxArchiveTotalBytes,
}) async {
  if (maxEntries <= 0 || maxFileBytes < 0 || maxTotalBytes < 0) {
    throw ArgumentError('归档限制参数无效。');
  }
  if (archive.length > maxEntries) {
    throw const DevelopmentStorageException('归档包含过多文件条目，未安装。');
  }
  final seen = <String>{};
  var declaredTotal = 0;
  // Validate every entry before any write, including case-insensitive macOS conflicts.
  for (final entry in archive) {
    final relative = safeArchivePath(entry.name);
    if (entry.isSymbolicLink || !seen.add(relative.toLowerCase())) {
      throw const DevelopmentStorageException('归档包含链接或重复路径，未安装。');
    }
    if (entry.isFile) {
      final declaredSize = entry.size;
      if (declaredSize < 0 || declaredSize > maxFileBytes) {
        throw const DevelopmentStorageException('归档包含超大单文件，未安装。');
      }
      if (declaredTotal > maxTotalBytes - declaredSize) {
        throw const DevelopmentStorageException('归档解压后总大小超出限制，未安装。');
      }
      declaredTotal += declaredSize;
    }
  }
  target = nativeFileSystemPath(target);
  final prefix = sourceRoot == null ? null : '${safeArchivePath(sourceRoot)}/';
  final targetExisted = await Directory(target).exists();
  final createdFiles = <String>[];
  final createdDirs = <String>[];

  Future<void> ensureDir(String dirPath) async {
    if (!targetExisted) {
      await Directory(dirPath).create(recursive: true);
      return;
    }
    final missing = <String>[];
    var current = p.normalize(dirPath);
    while (!await Directory(current).exists()) {
      missing.add(current);
      final parent = p.dirname(current);
      if (parent == current) break;
      current = parent;
    }
    for (final dir in missing.reversed) {
      await Directory(dir).create();
      createdDirs.add(dir);
    }
  }

  await Directory(target).create(recursive: true);
  var completed = 0;
  var totalWritten = 0;
  try {
    for (final entry in archive) {
      control?.check();
      var relative = safeArchivePath(entry.name);
      if (prefix != null) {
        if (!relative.startsWith(prefix)) continue;
        relative = relative.substring(prefix.length);
        if (relative.isEmpty) continue;
      }
      final out = p.join(target, relative);
      if (!p.isWithin(p.normalize(target), p.normalize(out))) {
        throw const DevelopmentStorageException('归档路径不合法。');
      }
      if (entry.isFile) {
        await ensureDir(File(out).parent.path);
        createdFiles.add(out);
        final fileStream = OutputFileStream(out);
        final bounded = _BoundedOutputStream(
          fileStream,
          maxFileBytes: maxFileBytes,
          maxTotalBytes: maxTotalBytes,
          getTotalWritten: () => totalWritten,
          addTotalWritten: (delta) => totalWritten += delta,
          control: control,
        );
        try {
          entry.writeContent(bounded);
        } finally {
          await fileStream.close();
        }
      } else {
        await ensureDir(out);
      }
      completed++;
      if (completed % 100 == 0 || completed == archive.length) {
        onProgress?.call(
          StorageMigrationProgress(
            '解压游戏包',
            completed: completed,
            total: archive.length,
          ),
        );
      }
    }
  } catch (_) {
    if (!targetExisted) {
      await deleteTreeIfExists(target);
    } else {
      for (final filePath in createdFiles.reversed) {
        final file = File(filePath);
        if (await file.exists()) {
          try {
            await file.delete();
          } on FileSystemException {
            // Best-effort cleanup of partially extracted files.
          }
        }
      }
      for (final dirPath in createdDirs.reversed) {
        final dir = Directory(dirPath);
        if (await dir.exists()) {
          try {
            await dir.delete();
          } on FileSystemException {
            // Keep directories that still contain pre-existing files.
          }
        }
      }
    }
    rethrow;
  }
}

/// Strip the publisher's long build folder before writing the game tree.
/// Every archive entry still passes preflight, including ignored siblings.
Future<void> extractGameZipSafe(
  Archive archive,
  String target, {
  DownloadControl? control,
  void Function(StorageMigrationProgress)? onProgress,
  int maxEntries = defaultMaxArchiveEntries,
  int maxFileBytes = defaultMaxArchiveFileBytes,
  int maxTotalBytes = defaultMaxArchiveTotalBytes,
}) async {
  final candidates = [
    for (final entry in archive)
      if (entry.isFile &&
          p.posix.basename(safeArchivePath(entry.name)) ==
              'Minecraft.Windows.exe' &&
          safeArchivePath(entry.name).split('/').length <= 2)
        p.posix.dirname(safeArchivePath(entry.name)),
  ];
  if (candidates.length != 1) {
    throw const DevelopmentStorageException('游戏包中没有唯一的游戏目录。');
  }
  await extractZipSafe(
    archive,
    target,
    sourceRoot: candidates.single == '.' ? null : candidates.single,
    control: control,
    onProgress: onProgress,
    maxEntries: maxEntries,
    maxFileBytes: maxFileBytes,
    maxTotalBytes: maxTotalBytes,
  );
}

Map<String, String> parseGamePatch(String text) {
  final data = jsonDecode(text);
  final entries = data['md5'];
  if (entries is! Map || entries.isEmpty) {
    throw const DevelopmentStorageException('游戏补丁清单无效。');
  }
  final hashes = <String, String>{};
  final lower = <String>{};
  for (final entry in entries.entries) {
    final key = safeArchivePath(entry.key as String);
    if (entry.value is! String ||
        !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(entry.value) ||
        !lower.add(key.toLowerCase())) {
      throw const DevelopmentStorageException('游戏清单包含无效摘要或重复路径。');
    }
    hashes[key] = entry.value.toLowerCase();
  }
  if (!hashes.containsKey('Minecraft.Windows.exe')) {
    throw const DevelopmentStorageException('游戏清单缺少主程序。');
  }
  return hashes;
}

Future<void> verifyGameFiles(
  String root,
  Map<String, String> hashes, {
  DownloadControl? control,
  void Function(StorageMigrationProgress)? onProgress,
}) async {
  root = nativeFileSystemPath(root);
  await rejectTreeLinks(root);
  // The authoritative patch is the allowlist: extra DLLs must not be loaded.
  await for (final entity in Directory(
    root,
  ).list(recursive: true, followLinks: false)) {
    if (entity is File) {
      final relative = p
          .relative(entity.path, from: root)
          .replaceAll('\\', '/');
      if (!hashes.containsKey(relative) &&
          !['patch.json', '.mcdev-game.json'].contains(relative)) {
        await entity.delete();
      }
    }
  }
  var count = 0;
  for (final entry in hashes.entries) {
    control?.check();
    final path = p.join(root, entry.key);
    if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.file ||
        (await md5.bind(File(path).openRead()).first).toString() !=
            entry.value) {
      throw DevelopmentStorageException('游戏文件校验失败：${entry.key}');
    }
    count++;
    if (count % 100 == 0 || count == hashes.length) {
      onProgress?.call(
        StorageMigrationProgress(
          '校验游戏文件',
          completed: count,
          total: hashes.length,
        ),
      );
    }
  }
}

Future<void> rejectTreeLinks(String root) async {
  root = nativeFileSystemPath(root);
  await for (final entity in Directory(
    root,
  ).list(recursive: true, followLinks: false)) {
    if (entity is Link) {
      throw const DevelopmentStorageException('游戏或模组文件包含符号链接，请使用完整的实际文件。');
    }
  }
}
