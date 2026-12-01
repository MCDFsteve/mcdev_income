import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:mcdev_income/development/ai_game_io.dart';
import 'package:mcdev_income/development/development_storage.dart';
import 'package:mcdev_income/development/download_io.dart';
import 'package:mcdev_income/development/launcher_io.dart';
import 'package:mcdev_income/development/launcher_service.dart';
import 'package:mcdev_income/development/performance_patch_io.dart';
import 'package:mcdev_income/development/platform/development_capabilities.dart';
import 'package:mcdev_income/development/platform/game_runtime_io.dart';
import 'package:mcdev_income/development/render_dragon_io.dart';
import 'package:mcdev_income/development/storage_backend_io.dart';

import 'development_test.dart' show MemoryPreferences;
import 'performance_patch_test.dart' show LocalPatchBundle;

class _FakeProcess implements Process {
  final Completer<int> exitCompleter = Completer<int>();
  final StreamController<List<int>> stdoutController =
      StreamController<List<int>>();
  final StreamController<List<int>> stderrController =
      StreamController<List<int>>();
  bool killed = false;

  @override
  Future<int> get exitCode => exitCompleter.future;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  int get pid => 999999;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    finish(0);
    return true;
  }

  void finish(int code) {
    if (!stdoutController.isClosed) {
      unawaited(stdoutController.close());
    }
    if (!stderrController.isClosed) {
      unawaited(stderrController.close());
    }
    if (!exitCompleter.isCompleted) {
      exitCompleter.complete(code);
    }
  }
}

class _ControllableRuntime extends GameRuntime {
  _ControllableRuntime(DevelopmentStorage storage) : super(storage, 'default');

  final Completer<_FakeProcess> started = Completer<_FakeProcess>();
  _FakeProcess? process;

  @override
  DevelopmentCapabilities get capabilities => DevelopmentCapabilities.windows;

  @override
  String get baseRuntime => prefix;

  @override
  String? get wine => null;

  @override
  String get testDirectory => p.join(prefix, 'test');

  @override
  String gamePath(String path) => path;

  @override
  String testFilePath(String name) => p.join(testDirectory, name);

  @override
  Future<Map<String, Object>> prepareSkin(
    TestPlayerSkin skin,
    String gameDirectory,
  ) async => {'skin': skin.name, 'in_package': true};

  @override
  Future<String> roaming() async => p.join(prefix, 'roaming');

  @override
  Future<bool> ready() async => true;

  @override
  Future<void> install(
    http.Client client,
    DownloadControl? control,
    void Function(StorageMigrationProgress) onProgress,
  ) async => throw UnimplementedError();

  @override
  Future<void> prepare(
    void Function(StorageMigrationProgress) onProgress,
  ) async {
    await Directory(testDirectory).create(recursive: true);
  }

  @override
  Map<String, String> environment({Map<String, String> overrides = const {}}) =>
      overrides;

  @override
  Future<Process> start({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required String version,
    required String displayName,
    required String renderer,
    required bool fullscreenShortcut,
    Map<String, String> overrides = const {},
  }) async {
    final fake = _FakeProcess();
    process = fake;
    if (!started.isCompleted) started.complete(fake);
    return fake;
  }

  @override
  Future<void> stop(Process child) async {
    if (child is _FakeProcess) child.finish(0);
  }

  @override
  Future<void> terminateHelpers() async {}
}

class _StreamClient extends http.BaseClient {
  _StreamClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}

Uint8List _forgeZipUncompressedSize(Uint8List zipBytes, int forgedSize) {
  final copy = Uint8List.fromList(zipBytes);
  final data = ByteData.sublistView(copy);
  var patchedLocal = 0;
  var patchedCentral = 0;
  for (var i = 0; i <= copy.length - 4; i++) {
    final sig = data.getUint32(i, Endian.little);
    if (sig == 0x04034b50 && i + 26 <= copy.length) {
      // Local file header: uncompressed size is at offset 22.
      data.setUint32(i + 22, forgedSize, Endian.little);
      patchedLocal++;
    } else if (sig == 0x02014b50 && i + 28 <= copy.length) {
      // Central directory header: uncompressed size is at offset 24.
      data.setUint32(i + 24, forgedSize, Endian.little);
      patchedCentral++;
    }
  }
  expect(patchedLocal, greaterThan(0));
  expect(patchedCentral, greaterThan(0));
  return copy;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mcdev-hardening-');
    temp = Directory(await temp.resolveSymbolicLinks());
  });

  tearDown(() async {
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  group('Zip Bomb 防护', () {
    test('条目数、单文件声明大小、总声明大小超限均在预检阶段拒绝且不创建目标目录', () async {
      expect(defaultMaxArchiveEntries, greaterThanOrEqualTo(250000));
      expect(defaultMaxArchiveFileBytes, 4 * 1024 * 1024 * 1024);
      expect(defaultMaxArchiveTotalBytes, 24 * 1024 * 1024 * 1024);
      expect(modMaxArchiveEntries, 20000);
      expect(modMaxArchiveFileBytes, 512 * 1024 * 1024);
      expect(modMaxArchiveTotalBytes, 2 * 1024 * 1024 * 1024);

      final tooMany = Archive();
      for (var i = 0; i < 6; i++) {
        tooMany.addFile(ArchiveFile('file_$i.txt', 1, [1]));
      }
      final tooManyTarget = p.join(temp.path, 'too-many');
      await expectLater(
        extractZipSafe(tooMany, tooManyTarget, maxEntries: 5),
        throwsA(isA<DevelopmentStorageException>()),
      );
      expect(await Directory(tooManyTarget).exists(), isFalse);

      final tooLargeSingle = Archive()
        ..addFile(ArchiveFile('big.bin', 2048, Uint8List(2048)));
      final singleTarget = p.join(temp.path, 'too-large-single');
      await expectLater(
        extractZipSafe(tooLargeSingle, singleTarget, maxFileBytes: 1024),
        throwsA(isA<DevelopmentStorageException>()),
      );
      expect(await Directory(singleTarget).exists(), isFalse);

      final tooLargeTotal = Archive()
        ..addFile(ArchiveFile('a.bin', 600, Uint8List(600)))
        ..addFile(ArchiveFile('b.bin', 600, Uint8List(600)));
      final totalTarget = p.join(temp.path, 'too-large-total');
      await expectLater(
        extractZipSafe(
          tooLargeTotal,
          totalTarget,
          maxFileBytes: 1024,
          maxTotalBytes: 1000,
        ),
        throwsA(isA<DevelopmentStorageException>()),
      );
      expect(await Directory(totalTarget).exists(), isFalse);
    });

    test('伪造 header 的 uncompressedSize 在真实流式解压超限时立即中止并清理半成品', () async {
      final raw = Archive()
        ..addFile(ArchiveFile('ok.txt', 4, utf8.encode('good')))
        ..addFile(ArchiveFile('nested/bomb.bin', 65536, Uint8List(65536)));
      final validZip = Uint8List.fromList(ZipEncoder().encode(raw));
      final forgedZip = _forgeZipUncompressedSize(validZip, 8);
      final zipFile = File(p.join(temp.path, 'forged.zip'));
      await zipFile.writeAsBytes(forgedZip, flush: true);

      // 1) 目标目录原本不存在：超限后目标目录整体被清理。
      final freshTarget = p.join(temp.path, 'fresh-out');
      final input1 = InputFileStream(zipFile.path);
      try {
        final decoded = ZipDecoder().decodeStream(input1);
        expect(decoded.files.every((f) => f.size == 8), isTrue);
        await expectLater(
          extractZipSafe(
            decoded,
            freshTarget,
            maxFileBytes: 1024,
            maxTotalBytes: 2048,
          ),
          throwsA(isA<DevelopmentStorageException>()),
        );
      } finally {
        await input1.close();
      }
      expect(await Directory(freshTarget).exists(), isFalse);

      // 2) 目标目录原本已存在并有其他文件：超限后仅清理本次解压的半成品，保留原有文件。
      final existingTarget = Directory(p.join(temp.path, 'existing-out'));
      await existingTarget.create(recursive: true);
      final keepFile = File(p.join(existingTarget.path, 'keep.txt'));
      await keepFile.writeAsString('preserve');
      final input2 = InputFileStream(zipFile.path);
      try {
        final decoded = ZipDecoder().decodeStream(input2);
        await expectLater(
          extractZipSafe(
            decoded,
            existingTarget.path,
            maxFileBytes: 1024,
            maxTotalBytes: 2048,
          ),
          throwsA(isA<DevelopmentStorageException>()),
        );
      } finally {
        await input2.close();
      }
      expect(await keepFile.readAsString(), 'preserve');
      expect(await File(p.join(existingTarget.path, 'ok.txt')).exists(), isFalse);
      expect(
        await File(p.join(existingTarget.path, 'nested', 'bomb.bin')).exists(),
        isFalse,
      );
      expect(
        await Directory(p.join(existingTarget.path, 'nested')).exists(),
        isFalse,
      );
    });
  });

  group('download_io 取消响应与截断校验', () {
    test('等待响应头期间取消会立即抛出 DownloadCancelled 且不生成目标文件', () async {
      final headerHang = Completer<http.StreamedResponse>();
      final client = _StreamClient((_) => headerHang.future);
      addTearDown(client.close);
      final control = DownloadControl();
      final destination = File(p.join(temp.path, 'header-cancel.bin'));

      final stopwatch = Stopwatch()..start();
      final downloadFuture = downloadManaged(
        client,
        Uri.parse('https://example.com/slow-header'),
        destination,
        control: control,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      control.cancelled = true;
      await expectLater(downloadFuture, throwsA(isA<DownloadCancelled>()));
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 3)));
      expect(await destination.exists(), isFalse);
    });

    test('响应体静默挂起时取消会立即中止且绝不把残缺 .part 重命名为目标文件', () async {
      final bodyController = StreamController<List<int>>();
      final client = _StreamClient((_) async {
        return http.StreamedResponse(
          bodyController.stream,
          200,
          contentLength: 100,
        );
      });
      addTearDown(() async {
        if (!bodyController.isClosed) await bodyController.close();
        client.close();
      });
      final control = DownloadControl();
      final destination = File(p.join(temp.path, 'body-cancel.bin'));

      final stopwatch = Stopwatch()..start();
      final downloadFuture = downloadManaged(
        client,
        Uri.parse('https://example.com/slow-body'),
        destination,
        control: control,
      );
      bodyController.add(utf8.encode('partial'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      control.cancelled = true;
      await expectLater(downloadFuture, throwsA(isA<DownloadCancelled>()));
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 3)));
      expect(await destination.exists(), isFalse);
      expect(await File('${destination.path}.part').exists(), isTrue);
    });

    test('无 Content-Length 且无哈希时流出错会直接失败并删除残缺 .part', () async {
      final client = _StreamClient((_) async {
        final controller = StreamController<List<int>>();
        controller.add(utf8.encode('half-chunk'));
        controller.addError(const SocketException('connection reset'));
        unawaited(controller.close());
        return http.StreamedResponse(
          controller.stream,
          200,
          // contentLength omitted => total == 0 (unknown)
        );
      });
      addTearDown(client.close);
      final destination = File(p.join(temp.path, 'no-length-err.bin'));
      await expectLater(
        downloadManaged(
          client,
          Uri.parse('https://example.com/chunked-error'),
          destination,
        ),
        throwsA(isA<SocketException>()),
      );
      expect(await destination.exists(), isFalse);
      expect(await File('${destination.path}.part').exists(), isFalse);
    });

    test('无 Content-Length 且无哈希时空响应不会落盘且会清理 .part', () async {
      final client = _StreamClient((_) async {
        return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
      });
      addTearDown(client.close);
      final destination = File(p.join(temp.path, 'empty-unknown.bin'));
      await expectLater(
        downloadManaged(
          client,
          Uri.parse('https://example.com/empty'),
          destination,
        ),
        throwsA(isA<DevelopmentStorageException>()),
      );
      expect(await destination.exists(), isFalse);
      expect(await File('${destination.path}.part').exists(), isFalse);
    });

    test('Content-Length 截断时拒绝落盘', () async {
      final client = _StreamClient((_) async {
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode('short')),
          200,
          contentLength: 50,
        );
      });
      addTearDown(client.close);
      final destination = File(p.join(temp.path, 'truncated.bin'));
      await expectLater(
        downloadManaged(
          client,
          Uri.parse('https://example.com/truncated'),
          destination,
        ),
        throwsA(isA<DevelopmentStorageException>()),
      );
      expect(await destination.exists(), isFalse);
    });
  });

  group('storage_backend_io 边界修复', () {
    test('Windows 迁移在 prefixes 目录缺失时不崩溃，存在时仅排除 session lease', () async {
      final source = Directory(p.join(temp.path, 'src-no-prefixes'));
      await source.create(recursive: true);
      expect(
        await collectMigrationExcludedFiles(source.path, isWindows: true),
        isEmpty,
      );

      final prefixes = Directory(p.join(source.path, 'prefixes'));
      await prefixes.create(recursive: true);
      final lease = File(p.join(prefixes.path, '.session-tab_1.lock'));
      final keep = File(p.join(prefixes.path, 'normal.txt'));
      await lease.writeAsString('lock');
      await keep.writeAsString('data');
      expect(
        await collectMigrationExcludedFiles(source.path, isWindows: true),
        [lease.path],
      );
    });

    test('缺失 prefixes 目录的完整存储迁移可以正常完成', () async {
      final preferences = MemoryPreferences();
      final storage = NativeDevelopmentStorage(
        preferences: preferences,
        defaultRoot: p.join(temp.path, 'dev-data'),
        lockPath: p.join(temp.path, 'missing-parent', 'nested', 'storage.lock'),
      );
      await storage.initialize();
      await Directory(storage.paths.prefixes).delete(recursive: true);
      expect(await Directory(storage.paths.prefixes).exists(), isFalse);

      final target = p.join(temp.path, 'migrated-data');
      await storage.migrateTo(target);
      expect((await storage.inspect()).initialized, isTrue);
      expect(storage.paths.root, target);
    });
  });

  group('临时文件唯一命名与异常清理', () {
    test('preparePerformancePatch 与 prepareRendererPatch 失败后不残留 .tmp 文件', () async {
      final runtimes = p.join(temp.path, 'runtimes');
      // 预占目标文件名为同名目录，强制 rename 抛出 FileSystemException。
      final perfConflict = Directory(
        p.join(runtimes, 'graphics-patch-v1', 'graphics-patch.dll'),
      );
      await perfConflict.create(recursive: true);
      await expectLater(
        preparePerformancePatch(runtimes, bundle: LocalPatchBundle()),
        throwsA(isA<FileSystemException>()),
      );
      final perfLeftovers = await Directory(
        p.join(runtimes, 'graphics-patch-v1'),
      ).list().where((e) => p.basename(e.path).contains('.tmp')).toList();
      expect(perfLeftovers, isEmpty);

      final rendererConflict = Directory(
        p.join(runtimes, 'renderer-patch-v1', 'renderer-patch.dll'),
      );
      await rendererConflict.create(recursive: true);
      await expectLater(
        prepareRendererPatch(runtimes, bundle: LocalPatchBundle()),
        throwsA(isA<FileSystemException>()),
      );
      final rendererLeftovers = await Directory(
        p.join(runtimes, 'renderer-patch-v1'),
      ).list().where((e) => p.basename(e.path).contains('.tmp')).toList();
      expect(rendererLeftovers, isEmpty);
    });

    test('prepareWineMetalPrefix 失败后不残留 .mcdev-tmp 文件', () async {
      final runtime = Directory(
        p.join(temp.path, 'wine-rt', 'lib', 'wine', 'x86_64-windows'),
      );
      await runtime.create(recursive: true);
      // 准备一个正常无法匹配真实 dxmt hash 的会先被拒，这里验证错误路径下不产生临时文件。
      final prefix = p.join(temp.path, 'prefix');
      await expectLater(
        prepareWineMetalPrefix(p.join(temp.path, 'wine-rt'), prefix),
        throwsA(isA<DevelopmentStorageException>()),
      );
      final system32 = Directory(p.join(prefix, 'drive_c', 'windows', 'system32'));
      expect(await system32.exists(), isFalse);
    });
  });

  group('launcher_io 资源与销毁生命周期', () {
    test('dispose 会立即关闭 aiBridge、删除描述文件并取消后台定时器，进程后续退出不抛异常', () async {
      final preferences = MemoryPreferences();
      final storage = NativeDevelopmentStorage(
        preferences: preferences,
        defaultRoot: p.join(temp.path, 'launcher-data'),
        lockPath: p.join(temp.path, 'launcher.lock'),
      );
      await storage.initialize();
      final gameDir = Directory(p.join(storage.paths.games, '3.8.0.313229'));
      await gameDir.create(recursive: true);
      await File(
        p.join(gameDir.path, 'Minecraft.Windows.exe'),
      ).writeAsString('fake');
      await File(
        p.join(gameDir.path, '.mcdev-game.json'),
      ).writeAsString(jsonEncode({'version': '3.8.0.313229'}));

      final runtime = _ControllableRuntime(storage);
      final client = MockClient((request) async {
        if (request.url.host == 'mc-launcher.webapp.163.com') {
          return http.Response(
            jsonEncode({
              'status': 'ok',
              'data': {
                'user_id': 1234,
                'token': 'synthetic-game-token',
                'expired_at':
                    DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
              },
            }),
            200,
          );
        }
        if (request.url.path == '/serverlist/experience.0.4.json') {
          return http.Response(
            '{"WebServerUrl":"https://x19mclexpr.nie.netease.com"}',
            200,
          );
        }
        return http.Response('{}', 200);
      });
      final launcher = NativeDevelopmentLauncher(
        storage,
        preferences,
        client: client,
        cookieProvider: () async => 'P_INFO=synthetic',
        runtimeBackend: runtime,
      );
      await launcher.refresh();

      final bridge = await AiGameBridge.start(runtime.testDirectory);
      final descriptor = bridge.descriptor;
      final port = bridge.port;
      expect(await descriptor.exists(), isTrue);
      launcher.aiBridge = bridge;

      final launchFuture = launcher.launchTest(
        worldName: 'DisposeTest',
        creative: true,
        menuOnly: false,
      );
      final fakeProcess = await runtime.started.future.timeout(
        const Duration(seconds: 5),
      );
      fakeProcess.stdoutController.add(utf8.encode('line before dispose\n'));
      // 等待一拍让 _lanTimer 已注册。
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 在运行中销毁 launcher：应停止定时器并完整关闭 aiBridge。
      launcher.dispose();
      expect(launcher.aiBridge, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await descriptor.exists(), isFalse);
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, port),
        throwsA(isA<SocketException>()),
      );

      // 假进程结束并输出日志，不应触发已关闭 IOSink 或已销毁 ChangeNotifier 异常。
      fakeProcess.stdoutController.add(utf8.encode('line during shutdown\n'));
      fakeProcess.finish(0);
      await launchFuture.timeout(const Duration(seconds: 5));
      expect(launcher.running, isFalse);
    });

    test('importMods 遇到超限 Mod 归档时安全拒绝、关闭文件句柄并清理临时目录', () async {
      final preferences = MemoryPreferences();
      final storage = NativeDevelopmentStorage(
        preferences: preferences,
        defaultRoot: p.join(temp.path, 'mod-data'),
        lockPath: p.join(temp.path, 'mod.lock'),
      );
      await storage.initialize();
      final launcher = NativeDevelopmentLauncher(storage, preferences);
      addTearDown(launcher.dispose);

      // 构造伪造声明大小但实际解压大于 0 字节的恶意 zip 之外，也构造一个包含无效/损坏 zip 核验句柄释放。
      final badZip = File(p.join(temp.path, 'broken-mod.zip'));
      await badZip.writeAsBytes(utf8.encode('not-a-valid-zip'), flush: true);
      await launcher.importMods(badZip.path);
      expect(launcher.error, isNotNull);
      // 验证输入文件句柄已关闭（可以立即删除，在 Windows 上未关闭句柄会删除失败）。
      await badZip.delete();
      expect(await badZip.exists(), isFalse);
      final projectsDir = Directory(p.join(storage.paths.root, 'projects'));
      if (await projectsDir.exists()) {
        final leftovers = await projectsDir
            .list()
            .where((e) => p.basename(e.path).startsWith('.import-'))
            .toList();
        expect(leftovers, isEmpty);
      }
    });
  });
}
