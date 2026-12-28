import 'dart:io';

import 'package:video_player/video_player.dart';

bool localFileExists(String? path) {
  if (path == null || path.isEmpty) return false;
  return File(path).existsSync();
}

VideoPlayerController createLocalVideoController(String path) {
  return VideoPlayerController.file(File(path));
}
