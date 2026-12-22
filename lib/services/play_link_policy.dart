/// Play channel: require authorized direct-file links, not platform page scraping.
/// This is a technical restriction, not a determination of copyright permission.
class PlayLinkPolicy {
  static const _restrictedProviders = <String>{
    'youtu.be', 'youtube.com', 'youtube-nocookie.com', 'googlevideo.com',
    'ytimg.com', 'pin.it', 'pinterest.com', 'pinimg.com',
    'flow.google.com', 'labs.google',
  };

  static void requireDirectProvider(Uri uri) {
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    if (uri.scheme != 'https' || host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const FormatException('استخدم رابط HTTPS مباشرًا وآمنًا للملف.');
    }
    for (final provider in _restrictedProviders) {
      if (host == provider || host.endsWith('.$provider')) {
        throw const FormatException('استخدم وسيلة التنزيل الرسمية لهذه المنصة، ثم استورد الملف من هاتفك.');
      }
    }
  }
}
