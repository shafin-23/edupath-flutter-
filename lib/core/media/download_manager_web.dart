import 'dart:async';

import '../network/api_client.dart';
import '../network/api_error.dart';
import '../storage/app_database.dart';
import 'download_manager.dart';

/// Web stub for [DownloadManager] since browsers do not support direct local
/// file playback via `dart:io`.
class WebDownloadManager implements DownloadManager {
  final _progressController = StreamController<Map<String, double>>.broadcast();

  @override
  Stream<Map<String, double>> get progressStream => _progressController.stream;

  @override
  Map<String, double> get activeProgress => const {};

  @override
  bool isDownloading(String lessonId) => false;

  @override
  Future<DownloadedMedia> downloadLesson({
    required String lessonId,
    required String mediaId,
    required String mimeType,
    String? directUrl,
  }) async {
    throw const ApiException(
      code: 'WEB_DOWNLOAD_UNSUPPORTED',
      message: 'Offline media downloads are available on the Android and iOS apps.',
    );
  }

  @override
  void cancelDownload(String lessonId) {}

  @override
  Future<void> deleteDownloadedLesson(String lessonId) async {}

  @override
  Future<void> clearAllDownloads() async {}

  @override
  Future<int> totalDownloadedBytes() async => 0;

  @override
  Future<void> dispose() => _progressController.close();
}

DownloadManager createDownloadManager({
  required ApiClient api,
  required AppDatabase db,
}) =>
    WebDownloadManager();
