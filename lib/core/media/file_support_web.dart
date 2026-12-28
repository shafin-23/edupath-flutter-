import 'package:video_player/video_player.dart';

bool localFileExists(String? path) => false;

VideoPlayerController createLocalVideoController(String path) {
  throw UnsupportedError('Local file video playback is not supported on Web.');
}
