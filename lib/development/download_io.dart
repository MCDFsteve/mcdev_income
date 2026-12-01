import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'development_storage.dart';

class DownloadCancelled implements Exception {}

class DownloadControl {
  bool _cancelled = false;
  final Completer<void> _onCancelled = Completer<void>();

  bool get cancelled => _cancelled;
  set cancelled(bool value) {
    _cancelled = value;
    if (value && !_onCancelled.isCompleted) {
      _onCancelled.complete();
    }
  }

  Future<void> get whenCancelled => _onCancelled.future;

  void check() {
    if (_cancelled) throw DownloadCancelled();
  }
}

/// Partial archives remain resumable. A completed archive is published only
/// after its transport length and authoritative digest have been checked.
Future<File> downloadManaged(
  http.Client client,
  Uri url,
  File destination, {
  String? expectedSha256,
  String? expectedMd5,
  DownloadControl? control,
  // Only for archives whose contents are checked against an official manifest
  // before installation. A .part file never qualifies as a completed cache.
  bool reuseCompleted = false,
  void Function(StorageMigrationProgress)? onProgress,
}) async {
  Future<bool> valid(File file) async {
    if (!await file.exists()) return false;
    if (expectedSha256 != null &&
        (await sha256.bind(file.openRead()).first).toString() !=
            expectedSha256) {
      return false;
    }
    if (expectedMd5 != null &&
        (await md5.bind(file.openRead()).first).toString() != expectedMd5) {
      return false;
    }
    return expectedSha256 != null || expectedMd5 != null;
  }

  Future<void> deletePartIfExists(File part) async {
    if (await part.exists()) {
      try {
        await part.delete();
      } on FileSystemException {
        // Best-effort cleanup.
      }
    }
  }

  if (await valid(destination)) return destination;
  if (reuseCompleted &&
      expectedSha256 == null &&
      expectedMd5 == null &&
      await destination.exists() &&
      await destination.length() > 0) {
    control?.check();
    return destination;
  }
  final part = File('${destination.path}.part');
  await destination.parent.create(recursive: true);
  for (var attempt = 0; attempt < 2; attempt++) {
    control?.check();
    var offset = await part.exists() ? await part.length() : 0;
    final request = http.Request('GET', url);
    request.headers['Accept-Encoding'] = 'identity';
    if (offset > 0) request.headers['Range'] = 'bytes=$offset-';
    final sendFuture = client.send(request);
    final http.StreamedResponse? maybeResponse;
    if (control == null) {
      maybeResponse = await sendFuture.timeout(const Duration(seconds: 30));
    } else {
      maybeResponse = await Future.any<http.StreamedResponse?>([
        sendFuture.timeout(const Duration(seconds: 30)),
        control.whenCancelled.then<http.StreamedResponse?>((_) => null),
      ]);
    }
    if (maybeResponse == null || (control?.cancelled ?? false)) {
      if (maybeResponse != null) {
        unawaited(
          maybeResponse.stream.drain<void>().catchError((Object _) {}),
        );
      } else {
        unawaited(
          sendFuture.then<void>(
            (lateResponse) =>
                lateResponse.stream.drain<void>().catchError((Object _) {}),
            onError: (Object _, StackTrace _) {},
          ),
        );
      }
      throw DownloadCancelled();
    }
    final response = maybeResponse;
    if (response.statusCode == 416 && offset > 0) {
      await response.stream.drain<void>();
      control?.check();
      if (await valid(part)) {
        control?.check();
        return part.rename(destination.path);
      }
      await deletePartIfExists(part);
      continue;
    }
    if (response.statusCode != 200 && response.statusCode != 206) {
      await response.stream.drain<void>();
      final reason = response.reasonPhrase?.trim();
      final detail = reason == null || reason.isEmpty
          ? 'HTTP ${response.statusCode}'
          : 'HTTP ${response.statusCode} $reason';
      throw DevelopmentStorageException('下载失败（$detail），可以重试。');
    }
    if (response.statusCode == 200) offset = 0;
    int? expectedTotal = response.contentLength == null
        ? null
        : offset + response.contentLength!;
    if (response.statusCode == 206) {
      final range = RegExp(
        r'^bytes (\d+)-(\d+)/(\d+)$',
      ).firstMatch(response.headers['content-range'] ?? '');
      if (range == null) {
        await response.stream.drain<void>();
        throw const DevelopmentStorageException('下载服务器返回了错误的续传范围。');
      }
      final start = int.parse(range[1]!);
      final end = int.parse(range[2]!);
      final totalLength = int.parse(range[3]!);
      final expectedChunkLength = end - start + 1;
      if (start != offset ||
          end < start ||
          totalLength <= end ||
          (response.contentLength != null &&
              response.contentLength != expectedChunkLength)) {
        await response.stream.drain<void>();
        throw const DevelopmentStorageException('下载服务器返回了错误的续传范围。');
      }
      expectedTotal = totalLength;
    }
    final output = part.openWrite(
      mode: offset > 0 ? FileMode.append : FileMode.write,
    );
    unawaited(output.done.catchError((Object _) {}));
    var completed = offset;
    var last = DateTime.fromMillisecondsSinceEpoch(0);
    final streamDone = Completer<void>();
    late final StreamSubscription<List<int>> subscription;
    subscription = response.stream
        .timeout(const Duration(seconds: 45))
        .listen(
          (chunk) {
            if (control?.cancelled ?? false) {
              unawaited(subscription.cancel().catchError((Object _) {}));
              if (!streamDone.isCompleted) {
                streamDone.completeError(DownloadCancelled());
              }
              return;
            }
            output.add(chunk);
            completed += chunk.length;
            if (DateTime.now().difference(last).inMilliseconds >= 150) {
              last = DateTime.now();
              onProgress?.call(
                StorageMigrationProgress(
                  '下载中',
                  completed: completed,
                  total: expectedTotal ?? 0,
                ),
              );
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!streamDone.isCompleted) {
              streamDone.completeError(error, stackTrace);
            }
          },
          onDone: () {
            if (!streamDone.isCompleted) {
              streamDone.complete();
            }
          },
          cancelOnError: true,
        );
    if (control != null) {
      unawaited(
        control.whenCancelled.then<void>((_) {
          if (!streamDone.isCompleted) {
            unawaited(subscription.cancel().catchError((Object _) {}));
            streamDone.completeError(DownloadCancelled());
          }
        }),
      );
    }
    var streamFailed = false;
    try {
      await streamDone.future;
      control?.check();
      await output.flush();
    } on DownloadCancelled {
      rethrow;
    } catch (_) {
      streamFailed = true;
      rethrow;
    } finally {
      await subscription.cancel().catchError((Object _) {});
      await output.close().catchError((Object _) {});
      if (streamFailed &&
          expectedTotal == null &&
          expectedSha256 == null &&
          expectedMd5 == null) {
        await deletePartIfExists(part);
      }
    }
    if (expectedTotal != null) {
      if (completed > expectedTotal) {
        await deletePartIfExists(part);
        throw const DevelopmentStorageException('下载文件大小异常，请重试。');
      }
      if (completed != expectedTotal) {
        throw const DevelopmentStorageException('下载尚未完成，重试时会继续下载。');
      }
    } else if (completed == 0) {
      await deletePartIfExists(part);
      throw const DevelopmentStorageException('下载响应为空或已中断，请重试。');
    }
    control?.check();
    onProgress?.call(const StorageMigrationProgress('校验下载文件'));
    if ((expectedSha256 != null || expectedMd5 != null) && !await valid(part)) {
      await deletePartIfExists(part);
      if (attempt == 0) continue;
      throw const DevelopmentStorageException('下载文件校验失败，未安装。');
    }
    control?.check();
    return part.rename(destination.path);
  }
  throw const DevelopmentStorageException('下载文件校验失败，请重试。');
}
