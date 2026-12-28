import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../network/api_client.dart';
import '../network/api_error.dart';
import '../storage/app_database.dart';
import 'download_manager.dart';

/// Native filesystem download manager for Android, iOS, and Desktop.
class IoDownloadManager implements DownloadManager {
  IoDownloadManager({
    required ApiClient api,
    required AppDatabase db,
  })  : _api = api,
        _db = db;

  final ApiClient _api;
  final AppDatabase _db;

  final Map<String, double> _progressByLesson = {};
  final Map<String, CancelToken> _cancelTokens = {};
  final _progressController = StreamController<Map<String, double>>.broadcast();

  @override
  Stream<Map<String, double>> get progressStream => _progressController.stream;

  @override
  Map<String, double> get activeProgress => Map.unmodifiable(_progressByLesson);

  @override
  bool isDownloading(String lessonId) => _cancelTokens.containsKey(lessonId);

  @override
  Future<DownloadedMedia> downloadLesson({
    required String lessonId,
    required String mediaId,
    required String mimeType,
    String? directUrl,
  }) async {
    if (_cancelTokens.containsKey(lessonId)) {
      throw const ApiException(
        code: 'ALREADY_DOWNLOADING',
        message: 'This lesson is already downloading.',
      );
    }

    final cancelToken = CancelToken();
    _cancelTokens[lessonId] = cancelToken;
    _emitProgress(lessonId, 0.01);

    final dir = await _mediaDirectory();
    final ext = _extensionForMime(mimeType);
    final tempPath = p.join(dir.path, '$lessonId$ext.part');
    final finalPath = p.join(dir.path, '$lessonId$ext');

    try {
      final downloadUrl = (directUrl != null && directUrl.isNotEmpty)
          ? directUrl
          : '/media/$mediaId/stream';

      await _api.dio.download(
        downloadUrl,
        tempPath,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            _emitProgress(lessonId, (received / total).clamp(0.01, 0.99));
          }
        },
      );

      final tempFile = File(tempPath);
      if (await File(finalPath).exists()) {
        await File(finalPath).delete();
      }
      final savedFile = await tempFile.rename(finalPath);
      final sizeBytes = await savedFile.length();

      final media = DownloadedMedia(
        lessonId: lessonId,
        mediaId: mediaId,
        localPath: savedFile.path,
        sizeBytes: sizeBytes,
        mimeType: mimeType,
        downloadedAt: DateTime.now().toUtc(),
      );

      await _db.saveDownloadedMedia(media);
      return media;
    } on DioException catch (e) {
      await _safeDelete(tempPath);
      throw ApiException.fromDio(e);
    } catch (e) {
      await _safeDelete(tempPath);
      rethrow;
    } finally {
      _cancelTokens.remove(lessonId);
      _progressByLesson.remove(lessonId);
      if (!_progressController.isClosed) {
        _progressController.add(Map.unmodifiable(_progressByLesson));
      }
    }
  }

  @override
  void cancelDownload(String lessonId) {
    _cancelTokens[lessonId]?.cancel('User cancelled download');
  }

  @override
  Future<void> deleteDownloadedLesson(String lessonId) async {
    final existing = await _db.getDownloadedMedia(lessonId);
    if (existing != null) {
      await _safeDelete(existing.localPath);
      await _db.removeDownloadedMedia(lessonId);
    }
  }

  @override
  Future<void> clearAllDownloads() async {
    for (final token in _cancelTokens.values) {
      token.cancel('Clearing downloads');
    }
    _cancelTokens.clear();
    _progressByLesson.clear();

    final dir = await _mediaDirectory();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  @override
  Future<int> totalDownloadedBytes() async {
    final all = await _db.getAllDownloadedMedia();
    var total = 0;
    for (final item in all) {
      if (item.fileExists) {
        total += item.sizeBytes;
      }
    }
    return total;
  }

  void _emitProgress(String lessonId, double value) {
    _progressByLesson[lessonId] = value;
    if (!_progressController.isClosed) {
      _progressController.add(Map.unmodifiable(_progressByLesson));
    }
  }

  Future<Directory> _mediaDirectory() async {
    final appDocs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDocs.path, 'offline_media'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _safeDelete(String filePath) async {
    try {
      final f = File(filePath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  String _extensionForMime(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('mp4')) return '.mp4';
    if (lower.contains('webm')) return '.webm';
    if (lower.contains('mpeg') || lower.contains('mp3')) return '.mp3';
    if (lower.contains('aac') || lower.contains('m4a')) return '.m4a';
    if (lower.contains('pdf')) return '.pdf';
    if (lower.contains('png')) return '.png';
    if (lower.contains('jpeg') || lower.contains('jpg')) return '.jpg';
    return '.bin';
  }

  @override
  Future<void> dispose() async {
    for (final token in _cancelTokens.values) {
      token.cancel();
    }
    await _progressController.close();
  }
}

DownloadManager createDownloadManager({
  required ApiClient api,
  required AppDatabase db,
}) =>
    IoDownloadManager(api: api, db: db);
