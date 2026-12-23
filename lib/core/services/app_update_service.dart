import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AppUpdateInfo {
  const AppUpdateInfo({required this.version, required this.buildNumber, required this.apkUrl, required this.releaseNotes, required this.forceUpdate, required this.sha256});
  final String version;
  final int buildNumber;
  final String apkUrl;
  final String releaseNotes;
  final bool forceUpdate;
  final String? sha256;
  factory AppUpdateInfo.fromMap(Map<String, dynamic> map) => AppUpdateInfo(
    version: map['version'] as String,
    buildNumber: (map['build_number'] as num).toInt(),
    apkUrl: map['apk_url'] as String,
    releaseNotes: (map['release_notes'] as String?) ?? '',
    forceUpdate: (map['force_update'] as bool?) ?? false,
    sha256: (map['sha256'] as String?)?.trim().toLowerCase(),
  );
}

class AppUpdateService {
  const AppUpdateService();

  Future<AppUpdateInfo?> checkForUpdate() async {
    if (!Platform.isAndroid) return null;
    try {
      final package = await PackageInfo.fromPlatform();
      final row = await Supabase.instance.client.from('app_releases')
        .select('version, build_number, apk_url, release_notes, force_update, min_supported_version, sha256')
        .eq('platform', 'android').eq('is_active', true)
        .order('build_number', ascending: false).limit(1).maybeSingle();
      if (row == null) return null;
      final latest = AppUpdateInfo.fromMap(row);
      final minVersion = row['min_supported_version'] as String?;
      final belowMinimum = minVersion != null && _compareVersions(package.version, minVersion) < 0;
      final hasNewBuild = latest.buildNumber > (int.tryParse(package.buildNumber) ?? 0);
      if (!hasNewBuild && !belowMinimum) return null;
      return AppUpdateInfo(
        version: latest.version, buildNumber: latest.buildNumber, apkUrl: latest.apkUrl,
        releaseNotes: latest.releaseNotes, forceUpdate: latest.forceUpdate || belowMinimum, sha256: latest.sha256,
      );
    } catch (_) { return null; }
  }

  Future<File> downloadApk(AppUpdateInfo update, {required void Function(double progress) onProgress}) async {
    final uri = Uri.tryParse(update.apkUrl);
    if (uri == null || uri.scheme != 'https') throw const FormatException('رابط التحديث غير صالح أو غير آمن.');
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) throw HttpException('فشل تنزيل التحديث (${response.statusCode}).');
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}${Platform.pathSeparator}holagramx_update.apk');
      final sink = file.openWrite();
      var received = 0; final total = response.contentLength;
      await for (final chunk in response) {
        received += chunk.length; sink.add(chunk);
        if (total > 0) onProgress(received / total);
      }
      await sink.flush(); await sink.close();
      if (await file.length() == 0) throw const HttpException('ملف التحديث فارغ.');
      final expected = update.sha256;
      if (expected != null && expected.isNotEmpty) {
        final actual = await sha256.bind(file.openRead()).first;
        if (actual.toString().toLowerCase() != expected) {
          await file.delete(); throw const FormatException('فشل التحقق من سلامة ملف التحديث.');
        }
      }
      onProgress(1); return file;
    } finally { client.close(force: true); }
  }

  Future<void> installApk(File file) async {
    final result = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
    if (result.type != ResultType.done) throw Exception(result.message.isEmpty ? 'تعذر فتح مُثبّت Android.' : result.message);
  }

  static int _compareVersions(String a, String b) {
    final left = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final right = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final x = i < left.length ? left[i] : 0, y = i < right.length ? right[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }
}
