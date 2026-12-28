import 'dart:async';

import '../network/api_client.dart';
import '../storage/app_database.dart';
import 'download_manager_io.dart'
    if (dart.library.js_interop) 'download_manager_web.dart' as impl;

abstract class DownloadManager {
  factory DownloadManager({
    required ApiClient api,
    required AppDatabase db,
  }) =>
      impl.createDownloadManager(api: api, db: db);

  Stream<Map<String, double>> get progressStream;
  Map<String, double> get activeProgress;
  bool isDownloading(String lessonId);

  Future<DownloadedMedia> downloadLesson({
    required String lessonId,
    required String mediaId,
    required String mimeType,
    String? directUrl,
  });

  void cancelDownload(String lessonId);
  Future<void> deleteDownloadedLesson(String lessonId);
  Future<void> clearAllDownloads();
  Future<int> totalDownloadedBytes();
  Future<void> dispose();
}
