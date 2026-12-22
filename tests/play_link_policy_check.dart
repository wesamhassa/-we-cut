import '../lib/services/play_link_policy.dart';

void rejected(String raw) {
  try {
    PlayLinkPolicy.requireDirectProvider(Uri.parse(raw));
  } on FormatException {
    return;
  }
  throw StateError('Unexpected allowed URL: $raw');
}
void main() {
  for (final raw in [
    'https://www.youtube.com/watch?v=123',
    'https://youtu.be/123',
    'https://rr1.googlevideo.com/videoplayback',
    'https://www.youtube-nocookie.com/embed/abc',
    'https://pin.it/example',
    'https://uk.pinterest.com/pin/123',
    'https://v1.pinimg.com/video.mp4',
    'https://flow.google.com/shared/video/abc',
    'https://labs.google/video',
    'https://YOUTUBE.COM./watch?v=123',
    'http://example.org/file.mp4',
    'https://user@example.org/file.mp4',
  ]) {
    rejected(raw);
  }
  for (final raw in [
    'https://example.org/file.mp4',
    'https://storage.googleapis.com/example/my-video.mp4?signature=example',
    'https://youtube.com.example.org/authorized-file.mp4',
  ]) {
    PlayLinkPolicy.requireDirectProvider(Uri.parse(raw));
  }
  print('Play authorized direct link policy: PASS');
}
