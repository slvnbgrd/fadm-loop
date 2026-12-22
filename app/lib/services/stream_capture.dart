// Captures raw bytes of a web radio stream for a given duration
// (replaces `curl --max-time N` from the script).
import 'dart:async';
import 'dart:io';

Future<int> captureStream(String url, File out, Duration duration,
    {Duration connectTimeout = const Duration(seconds: 8), Future<void>? stop}) async {
  final client = HttpClient()
    ..connectionTimeout = connectTimeout
    ..userAgent = 'FADM/1.0 (Android)';
  final sink = out.openWrite();
  var bytes = 0;
  try {
    final req = await client.getUrl(Uri.parse(url)).timeout(connectTimeout);
    req.followRedirects = true;
    req.maxRedirects = 5;
    final resp = await req.close().timeout(connectTimeout);
    if (resp.statusCode >= 400) {
      throw HttpException('HTTP ${resp.statusCode}', uri: Uri.parse(url));
    }
    final done = Completer<void>();
    late StreamSubscription<List<int>> sub;
    final timer = Timer(duration, () {
      sub.cancel();
      if (!done.isCompleted) done.complete();
    });
    stop?.then((_) {
      sub.cancel();
      if (!done.isCompleted) done.complete();
    });
    sub = resp.listen((chunk) {
      bytes += chunk.length;
      sink.add(chunk);
    }, onDone: () {
      if (!done.isCompleted) done.complete();
    }, onError: (Object e) {
      if (!done.isCompleted) done.complete();
    }, cancelOnError: true);
    await done.future;
    timer.cancel();
  } finally {
    await sink.flush();
    await sink.close();
    client.close(force: true);
  }
  return bytes;
}
