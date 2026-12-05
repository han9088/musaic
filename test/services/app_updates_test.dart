import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musaic/services/app_logger.dart';
import 'package:musaic/services/app_updates.dart';
import 'package:musaic/services/diagnostics/diagnostic_log.dart';
import 'package:musaic/services/diagnostics/diagnostic_report.dart';
import 'package:musaic_updater/musaic_updater.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const packageName = 'com.deskbtm.musaic';
  PackageInfo installed({String? installer}) => PackageInfo(
    appName: 'Musaic',
    packageName: packageName,
    version: '1.0.0',
    buildNumber: '1',
    installerStore: installer,
  );

  Future<Version?> unexpectedGitHub() async => fail('Unexpected GitHub check');

  for (final macos in [false, true]) {
    test('${macos ? 'macOS' : 'iOS'} checks its App Store release', () async {
      final result = await http.runWithClient(
        () => checkMusaicUpdate(
          installed(),
          platform: MockMusaicUpdateOS(ios: !macos, macos: macos),
          checkGitHubRelease: unexpectedGitHub,
        ),
        () => MockClient((request) async {
          expect(request.url.host, 'itunes.apple.com');
          expect(request.url.queryParameters['bundleId'], packageName);
          expect(
            request.url.queryParameters['entity'],
            macos ? 'desktopSoftware' : null,
          );
          return http.Response(
            jsonEncode({
              'resultCount': 1,
              'results': [
                {
                  'version': '1.1.0',
                  'trackViewUrl': 'https://apps.apple.com/app/id123',
                },
              ],
            }),
            200,
          );
        }),
      );
      expect(result, (version: '1.1.0', available: true));
    });
  }

  test('an Android Play install checks the Play listing', () async {
    final result = await http.runWithClient(
      () => checkMusaicUpdate(
        installed(installer: 'com.android.vending'),
        platform: MockMusaicUpdateOS(android: true),
        checkGitHubRelease: unexpectedGitHub,
      ),
      () => MockClient((request) async {
        expect(request.url.host, 'play.google.com');
        expect(request.url.queryParameters['id'], packageName);
        return http.Response('''
          <div class="hAyfc">
            <span class="BgcNfc">Current Version</span>
            <span class="htlgb">1.1.0</span>
          </div>
        ''', 200);
      }),
    );
    expect(result, (version: '1.1.0', available: true));
  });

  test('non-store installs use GitHub and compare the build number', () async {
    for (final (platform, installer) in [
      (MockMusaicUpdateOS(android: true), 'com.huawei.appmarket'),
      (MockMusaicUpdateOS(android: true), null),
      (MockMusaicUpdateOS(windows: true), null),
      (MockMusaicUpdateOS(linux: true), null),
      (MockMusaicUpdateOS(web: true), null),
    ]) {
      final result = await http.runWithClient(
        () => checkMusaicUpdate(
          installed(installer: installer),
          platform: platform,
          checkGitHubRelease: () async => Version.parse('1.0.0+2'),
        ),
        () => MockClient((request) async => fail('Unexpected store check')),
      );
      expect(result, (version: '1.0.0+2', available: true));
    }
  });

  test(
    'release checks include sanitized Dio entries in the diagnostic report',
    () async {
      addTearDown(diagnosticLog.talker.cleanHistory);

      Dio clientFor(int status, String body) =>
          createLoggedDio()..httpClientAdapter = _ReleaseAdapter(status, body);

      final version = await latestMusaicRelease(
        createClient: () => clientFor(200, '{"tag_name":"v1.0.0+2"}'),
      );
      expect(version.toString(), '1.0.0+2');
      expect(
        await latestMusaicRelease(createClient: () => clientFor(404, '')),
        isNull,
      );
      await expectLater(
        latestMusaicRelease(createClient: () => clientFor(503, 'private-body')),
        throwsA(isA<DioException>()),
      );

      final report = utf8.decode((await DiagnosticReport.create()).bytes);
      expect(report, contains('http-request GET api.github.com'));
      expect(report, contains('http-response GET api.github.com status=200'));
      expect(report, contains('http-error GET api.github.com status=503'));
      expect(report, isNot(contains('/repos/han9088')));
      expect(report, isNot(contains('tag_name')));
      expect(report, isNot(contains('private-')));
    },
  );
}

class _ReleaseAdapter implements HttpClientAdapter {
  _ReleaseAdapter(this.status, this.body);

  final int status;
  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(options.uri.path, '/repos/han9088/musaic/releases/latest');
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        'set-cookie': ['private-cookie'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
