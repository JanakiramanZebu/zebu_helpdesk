import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zebu_helpdesk/core/router/app_router.dart';
import 'package:zebu_helpdesk/core/router/routes.dart';
import 'package:zebu_helpdesk/core/update/app_release.dart';
import 'package:zebu_helpdesk/core/update/app_update_bridge.dart';
import 'package:zebu_helpdesk/core/update/app_update_controller.dart';
import 'package:zebu_helpdesk/core/update/app_update_repository.dart';
import 'package:zebu_helpdesk/core/update/update_gate.dart';
import 'package:zebu_helpdesk/core/update/update_info.dart';
import 'package:zebu_helpdesk/core/update/update_service.dart';

final _apk = List<int>.generate(5000, (i) => i % 251);
final _apkSha = sha256.convert(_apk).toString();

AppRelease _release({
  int code = 8,
  String? sha,
  int? size,
  bool mandatory = false,
  int? min,
}) => AppRelease(
  packageName: 'zebuhelpdesk.com',
  versionName: '1.0.1',
  versionCode: code,
  downloadUrl: '/api/v1/public/apps/zebuhelpdesk.com/download',
  sha256: sha ?? _apkSha,
  fileSize: size,
  releaseNotes: 'Faster ticket search',
  isMandatory: mandatory,
  minSupportedVersionCode: min,
);

/// The live answer for Zebu Echo, trimmed: the contract this app relies on.
Map<String, Object?> _payload() => {
  'name': 'Desk by Zebu',
  'package_name': 'zebuhelpdesk.com',
  'version_name': '1.0.1',
  'version_code': 8,
  'file_size': 5000,
  'sha256': _apkSha,
  'min_sdk': 24,
  'release_notes': 'One\r\nTwo',
  'published_at': '2026-12-02T07:31:44.303389Z',
  'download_url': '/api/v1/public/apps/zebuhelpdesk.com/download',
};

class _Adapter implements HttpClientAdapter {
  late ResponseBody Function(RequestOptions) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _Bridge implements AppUpdateBridge {
  bool allowed = true;
  final installed = <String>[];

  @override
  Future<bool> canRequestPackageInstalls() async => allowed;
  @override
  Future<void> openInstallPermissionSettings() async {}
  @override
  Future<void> installApk(String path) async => installed.add(path);
}

class _Repo implements AppUpdateRepository {
  AppRelease? release;
  Object? downloadError;
  int checks = 0;
  int downloads = 0;
  final file = File('${Directory.systemTemp.path}/zebu_update_fake.apk');

  @override
  Duration get retryDelay => Duration.zero;

  @override
  Future<AppRelease?> latest(String packageName) async {
    checks++;
    return release;
  }

  @override
  Future<File> download(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    downloads++;
    final error = downloadError;
    if (error != null) throw error;
    file.writeAsStringSync('apk');
    return file;
  }
}

void main() {
  group('AppRelease.fromJson', () {
    test('reads the live server shape', () {
      final r = AppRelease.fromJson(_payload())!;
      expect(r.versionCode, 8);
      expect(r.versionName, '1.0.1');
      expect(r.fileSize, 5000);
      expect(r.releaseNotes, 'One\nTwo');
      expect(r.isMandatory, isFalse);
      expect(r.minSupportedVersionCode, isNull);
    });

    test('nothing to offer without a URL, checksum or version', () {
      for (final key in ['download_url', 'sha256', 'version_code']) {
        expect(AppRelease.fromJson(_payload()..remove(key)), isNull);
      }
      expect(AppRelease.fromJson(null), isNull);
      expect(AppRelease.fromJson('junk'), isNull);
    });
  });

  group('decideUpdate', () {
    test('only a higher versionCode is an update', () {
      expect(decideUpdate(null, installedVersionCode: 7), UpdateKind.none);
      expect(
        decideUpdate(_release(), installedVersionCode: 7),
        UpdateKind.optional,
      );
      expect(
        decideUpdate(_release(), installedVersionCode: 8),
        UpdateKind.none,
      );
    });

    test('the CMS mandate forces it, but never without an APK to install', () {
      expect(
        decideUpdate(_release(), installedVersionCode: 7, cmsMandate: true),
        UpdateKind.mandatory,
      );
      expect(
        decideUpdate(null, installedVersionCode: 7, cmsMandate: true),
        UpdateKind.none,
      );
      expect(
        decideUpdate(_release(), installedVersionCode: 8, cmsMandate: true),
        UpdateKind.none,
      );
    });

    test('server flags force it too, if they are ever sent', () {
      expect(
        decideUpdate(_release(mandatory: true), installedVersionCode: 7),
        UpdateKind.mandatory,
      );
      expect(
        decideUpdate(_release(min: 8), installedVersionCode: 7),
        UpdateKind.mandatory,
      );
      expect(
        decideUpdate(_release(min: 7), installedVersionCode: 7),
        UpdateKind.optional,
      );
    });

    test('"Later" covers that version until it expires, never a mandate', () {
      final now = DateTime(2026, 12, 22, 9);
      final snooze = UpdateSnooze(
        versionCode: 8,
        until: now.add(const Duration(hours: 1)),
      );
      UpdateKind decide({int code = 8, bool mandate = false, DateTime? at}) =>
          decideUpdate(
            _release(code: code),
            installedVersionCode: 7,
            cmsMandate: mandate,
            snooze: snooze,
            now: at ?? now,
          );
      expect(decide(), UpdateKind.none);
      expect(
        decide(at: now.add(const Duration(hours: 2))),
        UpdateKind.optional,
      );
      expect(decide(code: 9), UpdateKind.optional);
      expect(decide(mandate: true), UpdateKind.mandatory);
    });
  });

  group('AppUpdateRepository', () {
    late Directory cache;
    late _Adapter adapter;
    late AppUpdateRepository repo;

    File cached(String name) => File('${cache.path}/app_update/$name');
    const apkName = 'zebuhelpdesk.com-8.apk';

    ResponseBody bytes(
      List<int> data, {
      int status = 200,
      Map<String, List<String>> headers = const {},
    }) => ResponseBody.fromBytes(
      data,
      status,
      headers: {
        'content-length': ['${data.length}'],
        'x-checksum-sha256': [_apkSha],
        ...headers,
      },
    );

    ResponseBody json(Object body, int status) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        'content-type': ['application/json'],
      },
    );

    Matcher failsWith(DownloadFailure failure) => throwsA(
      isA<AppUpdateDownloadException>().having(
        (e) => e.failure,
        'failure',
        failure,
      ),
    );

    setUp(() async {
      cache = await Directory.systemTemp.createTemp('zebu_update');
      Directory('${cache.path}/app_update').createSync();
      adapter = _Adapter();
      repo = AppUpdateRepository(
        Dio(BaseOptions(baseUrl: 'https://host'))..httpClientAdapter = adapter,
        cacheDir: () async => cache,
        retryDelay: Duration.zero,
      );
    });
    tearDown(() => cache.delete(recursive: true));

    test('latest: asks the public endpoint, without credentials', () async {
      adapter.handler = (_) => json({'success': true, 'data': _payload()}, 200);
      expect((await repo.latest('zebuhelpdesk.com'))!.versionCode, 8);
      final sent = adapter.requests.single;
      expect(
        sent.uri.toString(),
        'https://host/api/v1/public/apps/zebuhelpdesk.com',
      );
      expect(
        sent.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
    });

    test('latest: 404 and 429 mean nothing to offer, 500 throws', () async {
      for (final status in [404, 429]) {
        adapter.handler = (_) => json({'success': false}, status);
        expect(await repo.latest('x'), isNull);
      }
      adapter.handler = (_) => json({'success': false}, 500);
      await expectLater(repo.latest('x'), throwsA(isA<DioException>()));
    });

    test('downloads, verifies, renames and clears older files', () async {
      cached('zebuhelpdesk.com-7.apk').writeAsStringSync('old');
      adapter.handler = (_) => bytes(_apk);
      final progress = <int>[];
      final file = await repo.download(
        _release(sha: _apkSha.toUpperCase()),
        onProgress: (r, _) => progress.add(r),
      );
      expect(file.readAsBytesSync(), _apk);
      expect(progress.last, _apk.length);
      expect(cached(apkName).existsSync(), isTrue);
      expect(cached('$apkName.part').existsSync(), isFalse);
      expect(cached('zebuhelpdesk.com-7.apk').existsSync(), isFalse);
      expect(
        adapter.requests.single.uri.toString(),
        'https://host/api/v1/public/apps/zebuhelpdesk.com/download',
      );
    });

    test('a verified APK is reused without a request', () async {
      cached(apkName).writeAsBytesSync(_apk);
      expect((await repo.download(_release())).readAsBytesSync(), _apk);
      expect(adapter.requests, isEmpty);
    });

    test('resumes a partial file', () async {
      cached('$apkName.part').writeAsBytesSync(_apk.sublist(0, 1200));
      adapter.handler = (o) {
        expect(o.headers['Range'], 'bytes=1200-');
        return bytes(
          _apk.sublist(1200),
          status: 206,
          headers: {
            'content-range': ['bytes 1200-4999/5000'],
          },
        );
      };
      expect((await repo.download(_release())).readAsBytesSync(), _apk);
    });

    test('starts over when the server ignores Range', () async {
      cached('$apkName.part').writeAsBytesSync(_apk.sublist(0, 1200));
      adapter.handler = (_) => bytes(_apk);
      expect((await repo.download(_release())).readAsBytesSync(), _apk);
    });

    test('a connection dropped mid-file is retried from there', () async {
      adapter.handler = (o) {
        if (adapter.requests.length == 1) {
          return ResponseBody(
            () async* {
              yield Uint8List.fromList(_apk.sublist(0, 2000));
              throw const SocketException('dropped');
            }(),
            200,
            headers: {
              'content-length': ['5000'],
            },
          );
        }
        final from = int.parse(
          (o.headers['Range'] as String).replaceAll(RegExp(r'\D'), ''),
        );
        expect(from, greaterThan(0));
        return bytes(
          _apk.sublist(from),
          status: 206,
          headers: {
            'content-range': ['bytes $from-4999/5000'],
          },
        );
      };
      expect((await repo.download(_release())).readAsBytesSync(), _apk);
      expect(adapter.requests, hasLength(2));
    });

    test('a damaged file is deleted, never returned', () async {
      adapter.handler = (_) => ResponseBody.fromBytes([1, 2, 3], 200);
      await expectLater(
        repo.download(_release()),
        failsWith(DownloadFailure.checksum),
      );
      expect(Directory('${cache.path}/app_update').listSync(), isEmpty);
    });

    test('a newer release is not appended to the old partial file', () async {
      cached('$apkName.part').writeAsBytesSync(_apk.sublist(0, 1200));
      adapter.handler = (_) => bytes(
        [9, 9, 9],
        status: 206,
        headers: {
          'x-checksum-sha256': ['f' * 64],
        },
      );
      await expectLater(
        repo.download(_release()),
        failsWith(DownloadFailure.withdrawn),
      );
      expect(cached('$apkName.part').lengthSync(), 1200);
    });

    test('answers that a retry cannot fix are not retried', () async {
      for (final (status, failure) in [
        (404, DownloadFailure.withdrawn),
        (410, DownloadFailure.missing),
        (429, DownloadFailure.busy),
      ]) {
        adapter.requests.clear();
        adapter.handler = (_) => json({'success': false}, status);
        await expectLater(repo.download(_release()), failsWith(failure));
        expect(adapter.requests, hasLength(1));
      }
    });

    test('server errors are retried, then reported', () async {
      adapter.handler = (_) => json({'success': false}, 503);
      await expectLater(
        repo.download(_release()),
        failsWith(DownloadFailure.other),
      );
      expect(adapter.requests, hasLength(3));
    });

    test('cancelling at the last byte does not hand over the APK', () async {
      final cancel = CancelToken();
      adapter.handler = (_) => bytes(_apk);
      await expectLater(
        repo.download(
          _release(),
          cancelToken: cancel,
          onProgress: (r, _) {
            if (r == _apk.length) cancel.cancel();
          },
        ),
        throwsA(predicate((e) => e is DioException && CancelToken.isCancel(e))),
      );
      expect(cached(apkName).existsSync(), isFalse);
    });
  });

  // --- Controller and gate ---------------------------------------------------

  late _Repo repo;
  late _Bridge bridge;
  UpdateInfo? cms;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = _Repo()..release = _release();
    bridge = _Bridge();
    cms = null;
  });

  ProviderContainer container([List<dynamic> extra = const []]) {
    final c = ProviderContainer(
      overrides: [
        appUpdateRepositoryProvider.overrideWithValue(repo),
        appUpdateBridgeProvider.overrideWithValue(bridge),
        cmsVersionProvider.overrideWith((ref) async => cms),
        packageInfoProvider.overrideWith(
          (ref) async => PackageInfo(
            appName: 'Desk by Zebu',
            packageName: 'zebuhelpdesk.com',
            version: '1.0.0',
            buildNumber: '7',
          ),
        ),
        ...extra.cast(),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('AppUpdateController', () {
    test('"Later" silences the next automatic check, not a manual one', () async {
      final first = container();
      final c = first.read(appUpdateControllerProvider.notifier);
      await c.check(force: true);
      expect(
        first.read(appUpdateControllerProvider).kind,
        UpdateKind.optional,
      );
      await c.promptClosed();

      final next = container(); // the next app start
      final n = next.read(appUpdateControllerProvider.notifier);
      await n.check(force: true);
      expect(next.read(appUpdateControllerProvider).kind, UpdateKind.none);
      expect(await n.checkNow(), ManualCheckResult.updateShown);
      expect(next.read(appUpdateControllerProvider).kind, UpdateKind.optional);
    });

    test('a manual check ends "Later", so a re-check keeps the sheet', () async {
      final box = container();
      final c = box.read(appUpdateControllerProvider.notifier);
      await c.check(force: true);
      await c.promptClosed();
      expect(await c.checkNow(), ManualCheckResult.updateShown);

      await c.check(force: true); // the sheet is open; the app was reopened
      final s = box.read(appUpdateControllerProvider);
      expect(s.kind, UpdateKind.optional);
      expect(s.release, isNotNull);
    });

    test('"up to date" is only said when the server named a release', () async {
      final c = container().read(appUpdateControllerProvider.notifier);
      repo.release = _release(code: 7);
      expect(await c.checkNow(), ManualCheckResult.upToDate);
      repo.release = null; // 404 or 429
      expect(await c.checkNow(), ManualCheckResult.unavailable);
    });

    test('resumes do not ask again within the interval', () async {
      final c = container().read(appUpdateControllerProvider.notifier);
      await c.check(force: true);
      await c.onLifecycle(AppLifecycleState.resumed);
      expect(repo.checks, 1);
    });

    test('asks for the install permission, then continues on return', () async {
      bridge.allowed = false;
      final box = container();
      final c = box.read(appUpdateControllerProvider.notifier);
      UpdatePhase phase() => box.read(appUpdateControllerProvider).phase;
      await c.check(force: true);
      await c.startUpdate();
      expect(phase(), UpdatePhase.needsPermission);
      expect(bridge.installed, isEmpty);

      bridge.allowed = true;
      await c.onLifecycle(AppLifecycleState.resumed);
      expect(bridge.installed, hasLength(1));
      expect(phase(), UpdatePhase.awaitingInstaller);
    });

    test('back from the installer unchanged: offers to install again', () async {
      final box = container();
      final c = box.read(appUpdateControllerProvider.notifier);
      await c.check(force: true);
      await c.startUpdate();
      await c.onLifecycle(AppLifecycleState.paused);
      await c.onLifecycle(AppLifecycleState.resumed);
      expect(
        box.read(appUpdateControllerProvider).phase,
        UpdatePhase.notInstalled,
      );
      await c.install();
      expect(bridge.installed, hasLength(2));
      expect(repo.downloads, 1);
    });

    test('a release replaced mid-download is swapped for the new one', () async {
      final box = container();
      final c = box.read(appUpdateControllerProvider.notifier);
      await c.check(force: true);
      repo
        ..downloadError = const AppUpdateDownloadException(
          DownloadFailure.withdrawn,
          '',
        )
        ..release = _release(code: 9);
      await c.startUpdate();
      final s = box.read(appUpdateControllerProvider);
      expect(s.release!.versionCode, 9);
      expect(s.phase, UpdatePhase.idle);
    });
  });

  group('UpdateGate', () {
    Future<(ProviderContainer, GoRouter)> pumpGate(WidgetTester tester) async {
      final router = GoRouter(
        navigatorKey: rootNavigatorKey,
        initialLocation: Routes.splash,
        routes: [
          GoRoute(
            path: Routes.splash,
            builder: (_, _) => const Scaffold(body: Text('splash')),
          ),
          GoRoute(
            path: Routes.dashboard,
            builder: (_, _) => const Scaffold(body: Text('dashboard')),
          ),
          GoRoute(
            path: '/detail',
            builder: (_, _) => const Scaffold(body: Text('detail')),
          ),
        ],
      );
      addTearDown(router.dispose);
      final box = container([routerProvider.overrideWithValue(router)]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: box,
          child: MaterialApp.router(
            routerConfig: router,
            builder: (_, child) => UpdateGate(child: child!),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (box, router);
    }

    testWidgets('offers an optional update once past the splash', (
      tester,
    ) async {
      final (_, router) = await pumpGate(tester);
      expect(find.text('Update available'), findsNothing);

      router.go(Routes.dashboard);
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Faster ticket search'), findsOneWidget);
      expect(find.textContaining('You have 1.0.0.'), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsNothing);

      // Moving around the app does not bring it back.
      router.push('/detail');
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsNothing);
    });

    testWidgets('a manual check offers it again', (tester) async {
      final (box, router) = await pumpGate(tester);
      router.go(Routes.dashboard);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      await box.read(appUpdateControllerProvider.notifier).checkNow();
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
    });

    testWidgets('a mandatory update covers the app and swallows Back', (
      tester,
    ) async {
      final (box, router) = await pumpGate(tester);
      router.go(Routes.dashboard);
      await tester.pumpAndSettle();
      // The optional sheet is up when the mandate arrives.
      cms = const UpdateInfo(version: '1.0.1', downloadUrl: '', force: true);
      await box.read(appUpdateControllerProvider.notifier).check(force: true);
      await tester.pumpAndSettle();

      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('Update available'), findsNothing);
      expect(find.text('Later'), findsNothing);
      expect(find.text('dashboard').hitTestable(), findsNothing);

      router.push('/detail');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('detail'), findsOneWidget, reason: 'Back was swallowed');

      // Lifted: the app underneath is still where it was.
      cms = null;
      await box.read(appUpdateControllerProvider.notifier).check(force: true);
      await tester.pumpAndSettle();
      expect(find.text('Update required'), findsNothing);
      expect(find.text('detail'), findsOneWidget);
    });

    testWidgets('a server with nothing to offer changes nothing', (
      tester,
    ) async {
      repo.release = null;
      cms = const UpdateInfo(version: '9.9.9', downloadUrl: '', force: true);
      final (_, router) = await pumpGate(tester);
      router.go(Routes.dashboard);
      await tester.pumpAndSettle();
      expect(find.text('dashboard').hitTestable(), findsOneWidget);
    });
  });
}
