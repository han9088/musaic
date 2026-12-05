import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:musaic_updater/musaic_updater.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

import 'app_logger.dart';

typedef MusaicAppUpdate = ({String version, bool available});

Future<MusaicAppUpdate?> checkMusaicUpdate(
  PackageInfo installed, {
  MusaicUpdateOS? platform,
  Future<Version?> Function() checkGitHubRelease = latestMusaicRelease,
}) async {
  final os = platform ?? MusaicUpdateOS();
  final useStore = switch (os.currentOSType) {
    MusaicUpdateOSType.ios || MusaicUpdateOSType.macos => true,
    MusaicUpdateOSType.android =>
      installed.installerStore == 'com.android.vending',
    _ => false,
  };
  if (!useStore) {
    final latest = await checkGitHubRelease();
    if (latest == null) return null;
    return (
      version: latest.toString(),
      available: isMusaicUpdateAvailable(
        latest,
        installed.version,
        installed.buildNumber,
      ),
    );
  }

  final client = http.Client();
  try {
    final result = await MusaicUpdateChecker(
      client: client,
      upgraderOS: os,
      storeController: UpdateStoreController(onMacOS: AppStoreUpdateSource.new),
    ).check(packageInfo: installed).timeout(const Duration(seconds: 8));
    final latest = result.latestVersion;
    if (latest == null) return null;
    return (version: latest.toString(), available: result.updateAvailable);
  } finally {
    client.close();
  }
}

bool isMusaicUpdateAvailable(Version latest, String version, String build) {
  final installed = Version.parse(version);
  if (latest.build.isEmpty || build.isEmpty || installed.build.isNotEmpty) {
    return latest > installed;
  }
  return latest > Version.parse('$version+$build');
}

Future<Version?> latestMusaicRelease({
  Dio Function() createClient = createLoggedDio,
}) async {
  final client = createClient();
  try {
    final response = await client
        .getUri<String>(
          Uri.https('api.github.com', '/repos/han9088/musaic/releases/latest'),
          options: Options(
            headers: const {'Accept': 'application/vnd.github+json'},
            responseType: ResponseType.plain,
          ),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw StateError('Release check failed (${response.statusCode})');
    }
    final payload = jsonDecode(response.data ?? '');
    if (payload is! Map<String, dynamic> || payload['tag_name'] is! String) {
      throw const FormatException('Missing release tag');
    }
    return Version.parse(
      (payload['tag_name'] as String).replaceFirst(RegExp(r'^[vV]'), ''),
    );
  } on DioException catch (error) {
    if (error.response?.statusCode == 404) return null;
    rethrow;
  } finally {
    client.close(force: true);
  }
}
