import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/widgets/app_update_card.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/widgets/sim_ui.dart';
import 'package:flutter_jtt808_simulator/src/services/app_update_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

class _AssetLoader extends AssetLoader {
  const _AssetLoader(this.zh, this.en);
  final Map<String, dynamic> zh;
  final Map<String, dynamic> en;
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      locale.languageCode == 'en' ? en : zh;
}

void main() {
  late Map<String, dynamic> zh;
  late Map<String, dynamic> en;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    zh =
        jsonDecode(await File('assets/translations/zh.json').readAsString())
            as Map<String, dynamic>;
    en =
        jsonDecode(await File('assets/translations/en.json').readAsString())
            as Map<String, dynamic>;
  });

  test('compareVersions handles prefixes, build numbers, and prereleases', () {
    expect(AppUpdateService.compareVersions('v1.2.0', '1.1.0+3'), greaterThan(0));
    expect(AppUpdateService.compareVersions('1.1.1', '1.1.0'), greaterThan(0));
    expect(AppUpdateService.compareVersions('2.0.0', '1.9.9'), greaterThan(0));
    expect(AppUpdateService.compareVersions('v1.1.0', '1.1.0+9'), 0);
    expect(
      AppUpdateService.compareVersions('1.2.0-beta.1', '1.2.0'),
      lessThan(0),
    );
    expect(
      AppUpdateService.compareVersions('1.2.0-beta.2', '1.2.0-beta.1'),
      greaterThan(0),
    );
  });

  test('isSafeGitHubUrl allows only HTTPS GitHub hosts', () {
    expect(
      AppUpdateService.isSafeGitHubUrl(
        'https://github.com/Marks1996/flutter_jtt808_simulator/releases/tag/v1.2.0',
      ),
      isTrue,
    );
    expect(
      AppUpdateService.isSafeGitHubUrl(
        'https://objects.githubusercontent.com/assets/app.dmg',
      ),
      isTrue,
    );
    expect(
      AppUpdateService.isSafeGitHubUrl('http://github.com/a/b'),
      isFalse,
    );
    expect(
      AppUpdateService.isSafeGitHubUrl('https://evil.example/app.exe'),
      isFalse,
    );
    expect(
      AppUpdateService.isSafeGitHubUrl('javascript:alert(1)'),
      isFalse,
    );
  });

  test('checkForUpdate parses release assets and maps platform installers', () async {
    final dio = Dio()
      ..httpClientAdapter = _FakeAdapter((options) async {
        expect(options.uri.host, 'api.github.com');
        return ResponseBody.fromString(
          jsonEncode({
            'tag_name': 'v1.2.0',
            'html_url':
                'https://github.com/Marks1996/flutter_jtt808_simulator/releases/tag/v1.2.0',
            'body': 'Added update check and bug fixes.',
            'published_at': '2026-12-22T08:00:00Z',
            'draft': false,
            'prerelease': false,
            'assets': [
              {
                'name': 'JT808Simulator-v1.2.0-windows-x64-portable.zip',
                'browser_download_url':
                    'https://github.com/Marks1996/flutter_jtt808_simulator/releases/download/v1.2.0/portable.zip',
                'size': 20 * 1024 * 1024,
              },
              {
                'name': 'JT808Simulator-v1.2.0-windows-x64-setup.exe',
                'browser_download_url':
                    'https://github.com/Marks1996/flutter_jtt808_simulator/releases/download/v1.2.0/setup.exe',
                'size': 15 * 1024 * 1024,
              },
              {
                'name': 'JT808Simulator-v1.2.0-macos.dmg',
                'browser_download_url':
                    'https://github.com/Marks1996/flutter_jtt808_simulator/releases/download/v1.2.0/app.dmg',
                'size': 25 * 1024 * 1024,
              },
              {
                'name': 'untrusted.apk',
                'browser_download_url': 'https://evil.example/untrusted.apk',
                'size': 1024,
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

    final service = AppUpdateService(
      dio: dio,
      currentVersionLoader: () async => '1.1.0+3',
    );
    final info = await service.checkForUpdate();
    expect(info.hasUpdate, isTrue);
    expect(info.latestVersion, '1.2.0');
    expect(info.assets, hasLength(3)); // Untrusted host filtered out.
    expect(
      info.recommendedAsset(TargetPlatform.windows)?.name,
      'JT808Simulator-v1.2.0-windows-x64-setup.exe',
    );
    expect(
      info.recommendedAsset(TargetPlatform.macOS)?.name,
      'JT808Simulator-v1.2.0-macos.dmg',
    );
    expect(info.recommendedAsset(TargetPlatform.android), isNull);
  });

  test('checkForUpdate maps 404, 429, and draft responses cleanly', () async {
    Future<AppUpdateException> expectKey(
      int status,
      Map<String, dynamic> body,
    ) async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (_) async => ResponseBody.fromString(
            jsonEncode(body),
            status,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          ),
        );
      final service = AppUpdateService(
        dio: dio,
        currentVersionLoader: () async => '1.1.0',
      );
      try {
        await service.checkForUpdate();
        fail('Expected AppUpdateException');
      } on AppUpdateException catch (e) {
        return e;
      }
    }

    expect((await expectKey(404, {'message': 'Not Found'})).key, 'no_release');
    expect((await expectKey(429, {'message': 'Rate limit'})).key, 'rate_limited');
    expect(
      (await expectKey(200, {'tag_name': 'v1.2.0', 'draft': true})).key,
      'no_release',
    );
  });

  testWidgets('AppUpdateCard checks updates and opens dialog on mobile width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio()
      ..httpClientAdapter = _FakeAdapter(
        (_) async => ResponseBody.fromString(
          jsonEncode({
            'tag_name': 'v1.2.0',
            'html_url':
                'https://github.com/Marks1996/flutter_jtt808_simulator/releases/tag/v1.2.0',
            'body': '优化更新检查与问题修复。',
            'published_at': '2026-12-22T08:00:00Z',
            'assets': [
              {
                'name': 'JT808Simulator-v1.2.0-macos.dmg',
                'browser_download_url':
                    'https://github.com/Marks1996/flutter_jtt808_simulator/releases/download/v1.2.0/app.dmg',
                'size': 25 * 1024 * 1024,
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
    final service = AppUpdateService(
      dio: dio,
      currentVersionLoader: () async => '1.1.0',
    );

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        assetLoader: _AssetLoader(zh, en),
        child: ProviderScope(
          overrides: [appUpdateServiceProvider.overrideWithValue(service)],
          child: Builder(
            builder: (context) => ScreenUtilInit(
              designSize: const Size(390, 844),
              builder: (_, _) => ShadApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                home: const Scaffold(
                  body: SingleChildScrollView(
                    padding: EdgeInsets.all(12),
                    child: AppUpdateCard(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前版本：v1.1.0'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('check-update-btn')));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.2.0'), findsOneWidget);
    expect(find.text('优化更新检查与问题修复。'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-open-release')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
