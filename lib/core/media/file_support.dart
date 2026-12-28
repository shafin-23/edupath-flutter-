import 'file_support_io.dart'
    if (dart.library.js_interop) 'file_support_web.dart' as impl;
import 'package:video_player/video_player.dart';

/// Platform-safe check for whether a downloaded lesson file exists on disk.
bool localFileExists(String? path) => impl.localFileExists(path);

/// Creates a local-file video controller on mobile/desktop platforms.
VideoPlayerController createLocalVideoController(String path) =>
    impl.createLocalVideoController(path);
