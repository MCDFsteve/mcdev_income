import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

const int defaultMaxLogFileBytes = 5 * 1024 * 1024;
const int _maxPendingLines = 2000;
const int _maxBatchBytes = 64 * 1024;

String? _logFilePath;
bool _initialized = false;
int _maxLogFileBytes = defaultMaxLogFileBytes;
final Queue<String> _pendingLines = Queue<String>();
Future<void>? _drainFuture;

Future<void> init({
  String appFolderName = 'ConsMelt',
  String? logDirectory,
  int maxFileBytes = defaultMaxLogFileBytes,
}) async {
  if (_initialized) {
    return;
  }
  _initialized = true;
  _maxLogFileBytes = maxFileBytes > 0 ? maxFileBytes : defaultMaxLogFileBytes;

  final logDir = (logDirectory != null && logDirectory.isNotEmpty)
      ? logDirectory
      : _resolveLogDir(appFolderName);
  try {
    await Directory(logDir).create(recursive: true);
    _logFilePath = '$logDir${Platform.pathSeparator}app.log';
  } catch (_) {
    // Best-effort logging: never crash startup if the log path is not writable.
    _logFilePath = null;
  }

  _writeLine('===== app start =====');
  final path = _logFilePath;
  if (path != null) {
    _writeLine('log file: $path');
  }
}

String? get logFilePath => _logFilePath;

void info(String message) => _writeLine('INFO  $message');

void warn(String message) => _writeLine('WARN  $message');

void error(String message, Object error, StackTrace stack) {
  _writeLine('ERROR $message\n$error\n$stack');
}

void flutterError(FlutterErrorDetails details) {
  final stack = details.stack ?? StackTrace.empty;
  _writeLine('FLUTTER ${details.exceptionAsString()}\n$stack');
  FlutterError.presentError(details);
}

Future<void> flush() async {
  while (_drainFuture != null ||
      (_pendingLines.isNotEmpty && _logFilePath != null)) {
    if (_drainFuture == null &&
        _pendingLines.isNotEmpty &&
        _logFilePath != null) {
      _scheduleDrain();
    }
    final active = _drainFuture;
    if (active == null) {
      break;
    }
    await active;
  }
}

@visibleForTesting
Future<void> resetForTesting() async {
  await flush();
  _pendingLines.clear();
  _logFilePath = null;
  _initialized = false;
  _maxLogFileBytes = defaultMaxLogFileBytes;
}

void _writeLine(String message) {
  final timestamp = DateTime.now().toIso8601String();
  final line = '[$timestamp] $message';
  debugPrint(line);
  if (_logFilePath == null) {
    return;
  }
  if (_pendingLines.length >= _maxPendingLines) {
    _pendingLines.removeFirst();
  }
  _pendingLines.addLast('$line\n');
  _scheduleDrain();
}

void _scheduleDrain() {
  if (_drainFuture != null || _logFilePath == null) {
    return;
  }
  final future = _drainQueue();
  _drainFuture = future;
  future.whenComplete(() {
    if (identical(_drainFuture, future)) {
      _drainFuture = null;
      if (_pendingLines.isNotEmpty && _logFilePath != null) {
        _scheduleDrain();
      }
    }
  });
}

Future<void> _drainQueue() async {
  while (_pendingLines.isNotEmpty) {
    final path = _logFilePath;
    if (path == null) {
      _pendingLines.clear();
      return;
    }
    final file = File(path);
    try {
      var currentLength = await file.exists() ? await file.length() : 0;
      final firstLine = _pendingLines.removeFirst();
      var batchBytes = utf8.encode(firstLine).length;
      if (currentLength > 0 && currentLength + batchBytes > _maxLogFileBytes) {
        await _rotateLogFile(file);
        currentLength = 0;
      }

      final buffer = StringBuffer(firstLine);
      while (_pendingLines.isNotEmpty && batchBytes < _maxBatchBytes) {
        final nextLine = _pendingLines.first;
        final nextBytes = utf8.encode(nextLine).length;
        if (currentLength + batchBytes + nextBytes > _maxLogFileBytes) {
          break;
        }
        buffer.write(_pendingLines.removeFirst());
        batchBytes += nextBytes;
      }

      await file.writeAsString(
        buffer.toString(),
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Best-effort logging; ignore file system errors.
    }
  }
}

Future<void> _rotateLogFile(File file) async {
  final backup = File('${file.path}.1');
  if (await backup.exists()) {
    await backup.delete();
  }
  if (await file.exists()) {
    await file.rename(backup.path);
  }
}

String _resolveLogDir(String appFolderName) {
  return resolveLogDirectoryForPlatform(
    appFolderName: appFolderName,
    isWindows: Platform.isWindows,
    isMacOS: Platform.isMacOS,
    isLinux: Platform.isLinux,
    isAndroid: Platform.isAndroid,
    isIOS: Platform.isIOS,
    environment: Platform.environment,
    systemTempPath: Directory.systemTemp.path,
    pathSeparator: Platform.pathSeparator,
  );
}

@visibleForTesting
String resolveLogDirectoryForPlatform({
  required String appFolderName,
  required bool isWindows,
  required bool isMacOS,
  required bool isLinux,
  required bool isAndroid,
  required bool isIOS,
  required Map<String, String> environment,
  required String systemTempPath,
  required String pathSeparator,
}) {
  if (isWindows) {
    final base = environment['LOCALAPPDATA'] ?? environment['APPDATA'];
    if (base != null && base.isNotEmpty) {
      return '$base$pathSeparator$appFolderName${pathSeparator}logs';
    }
  }

  if (isMacOS) {
    final home = environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return '$home${pathSeparator}Library${pathSeparator}Logs$pathSeparator$appFolderName';
    }
  }

  if (isLinux) {
    final home = environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return '$home$pathSeparator.local${pathSeparator}share$pathSeparator$appFolderName${pathSeparator}logs';
    }
  }

  if (isAndroid || isIOS) {
    return '$systemTempPath$pathSeparator$appFolderName${pathSeparator}logs';
  }

  return '$systemTempPath$pathSeparator$appFolderName${pathSeparator}logs';
}
