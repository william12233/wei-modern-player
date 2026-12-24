/// WebDAV browsing + streaming auth.
///
/// Pure protocol logic (URL normalisation, PROPFIND parsing,
/// Basic/Digest auth) is separated from the HTTP call so it is
/// unit-tested without a server. Passwords never enter URLs,
/// history keys or logs: streaming passes an Authorization header
/// to the engine instead.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../crash_log.dart';
import '../l10n.dart';
import '../open_request.dart';

/// One configured server. The password is NOT part of this model;
/// it lives in platform secure storage keyed by [id]
/// (see webdav_store.dart) and is only read at connect/play time.
class WebDavServer {
  const WebDavServer({
    required this.id,
    required this.name,
    required this.url,
    required this.username,
  });

  final String id;
  final String name;

  /// Normalised base URL (http/https, trailing slash).
  final String url;
  final String username;

  WebDavServer copyWith({String? name, String? url, String? username}) =>
      WebDavServer(
        id: id,
        name: name ?? this.name,
        url: url ?? this.url,
        username: username ?? this.username,
      );

  Map<String, Object?> toJson() =>
      {'id': id, 'name': name, 'url': url, 'username': username};

  static WebDavServer? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final url = raw['url'];
    final username = raw['username'];
    if (id is! String || id.isEmpty) return null;
    if (name is! String || url is! String || username is! String) {
      return null;
    }
    final normalised = normalizeWebDavUrl(url);
    if (normalised == null) return null;
    return WebDavServer(
        id: id, name: name, url: normalised, username: username);
  }

  @override
  bool operator ==(Object other) =>
      other is WebDavServer &&
      other.id == id &&
      other.name == name &&
      other.url == url &&
      other.username == username;

  @override
  int get hashCode => Object.hash(id, name, url, username);
}

/// Normalise a user-typed WebDAV address, or null when it is not
/// an http(s) URL. `dav.mypikpak.com` (no scheme) becomes
/// `https://dav.mypikpak.com/`; a bare host gets a trailing slash so
/// relative resolution treats it as a collection. Embedded
/// credentials are rejected — they would leak into history/logs;
/// the account fields exist for that.
String? normalizeWebDavUrl(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  // Earlier builds hinted the wrong PikPak host; correct it so
  // already-saved servers start working without re-entry.
  final host = uri.host == 'dav.pikpak.com' ? 'dav.mypikpak.com' : uri.host;
  var path = uri.path;
  if (path.isEmpty) path = '/';
  if (!path.endsWith('/')) path = '$path/';
  return Uri(
    scheme: uri.scheme,
    host: host,
    port: uri.hasPort ? uri.port : null,
    path: path,
  ).toString();
}

/// One entry of a PROPFIND Depth:1 listing.
class WebDavEntry {
  const WebDavEntry({
    required this.name,
    required this.url,
    required this.isDirectory,
    this.sizeBytes,
    this.modified,
    this.contentType,
  });

  /// Display name (percent-decoded last path segment).
  final String name;

  /// Absolute URL (percent-encoded, directories end with `/`).
  final String url;
  final bool isDirectory;
  final int? sizeBytes;
  final DateTime? modified;
  final String? contentType;

  bool get isMedia => !isDirectory && isMediaExtension(extensionOf(name));
  bool get isSubtitle => !isDirectory && isSubtitleExtension(extensionOf(name));
}

enum WebDavErrorKind {
  auth,
  notFound,
  server,
  network,
  invalidUrl,
  host,
  timeout
}

class WebDavException implements Exception {
  const WebDavException(this.kind, [this.statusCode]);
  final WebDavErrorKind kind;
  final int? statusCode;

  /// Plain-language message for the UI; never contains the URL,
  /// username or password.
  String get message => switch (kind) {
        WebDavErrorKind.auth => tr('帳號或密碼錯誤（PikPak 請用 WebDAV 專用帳號密碼，不是登入密碼）'),
        WebDavErrorKind.notFound => tr('找不到這個資料夾'),
        WebDavErrorKind.server => trf('伺服器回應錯誤（{0}）', [statusCode ?? '?']),
        WebDavErrorKind.network => tr('連不上伺服器，請檢查位址與網路'),
        WebDavErrorKind.host => tr('找不到伺服器位址，請檢查位址是否正確'),
        WebDavErrorKind.timeout => tr('連線逾時，請檢查網路後再試'),
        WebDavErrorKind.invalidUrl =>
          tr('位址格式不正確，請輸入 http:// 或 https:// 開頭的 WebDAV 位址'),
      };

  @override
  String toString() => 'WebDavException($kind, $statusCode)';
}

String basicAuthHeader(String username, String password) =>
    'Basic ${base64Encode(utf8.encode('$username:$password'))}';

/// Headers the playback engine needs to stream from [server].
/// Empty when no account is configured (anonymous server).
Map<String, String> webDavStreamHeaders(WebDavServer server, String password) {
  if (server.username.isEmpty && password.isEmpty) return const {};
  return {'Authorization': basicAuthHeader(server.username, password)};
}

/// Stable, password-free identity for resume/history:
/// `webdav:<serverId>:<encoded path>`. The history page resolves
/// it back through the stored server + secure-storage password.
String webDavIdentity(String serverId, String url) =>
    'webdav:$serverId:${Uri.parse(url).path}';

({String serverId, String path})? parseWebDavIdentity(String identity) {
  if (!identity.startsWith('webdav:')) return null;
  final rest = identity.substring('webdav:'.length);
  final sep = rest.indexOf(':');
  if (sep <= 0) return null;
  final path = rest.substring(sep + 1);
  if (!path.startsWith('/')) return null;
  return (serverId: rest.substring(0, sep), path: path);
}

/// Absolute URL for an identity path on [server].
String webDavUrlForPath(WebDavServer server, String path) {
  final base = Uri.parse(server.url);
  return base.replace(path: path).toString();
}

String _xmlUnescape(String text) => text
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAllMapped(
        RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
    .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'),
        (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
    .replaceAll('&amp;', '&');

String? _tagText(String xml, String localName) {
  final match = RegExp(
          '<(?:[A-Za-z0-9_-]+:)?$localName(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_-]+:)?$localName>')
      .firstMatch(xml);
  return match == null ? null : _xmlUnescape(match.group(1)!.trim());
}

bool _isCollection(String responseXml) =>
    RegExp(r'<(?:[A-Za-z0-9_-]+:)?collection\s*/>').hasMatch(responseXml);

/// Parse a PROPFIND multistatus body. [requestUrl] is the listed
/// collection itself; its own response entry is dropped. Hrefs may
/// be absolute URLs, absolute paths or relative (all three occur
/// in the wild; PikPak returns absolute paths). Entries are
/// sorted folders-first, then by name.
List<WebDavEntry> parsePropfind(String body, {required String requestUrl}) {
  final requestUri = Uri.parse(requestUrl);
  String normalisedPath(String url) {
    var path = Uri.parse(url).path;
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return path;
  }

  final selfPath = normalisedPath(requestUrl);
  final entries = <WebDavEntry>[];
  final responsePattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?response(?:\s[^>]*)?>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?response>');
  for (final match in responsePattern.allMatches(body)) {
    final xml = match.group(1)!;
    final href = _tagText(xml, 'href');
    if (href == null || href.isEmpty) continue;
    // Resolve against the request URL. Hrefs arrive percent-
    // encoded; keep them encoded for the wire.
    final resolved = requestUri.resolve(href);
    if (resolved.host != requestUri.host) continue;
    final isDir = _isCollection(xml) || resolved.path.endsWith('/');
    var url = resolved.toString();
    if (isDir && !url.endsWith('/')) url = '$url/';
    if (normalisedPath(url) == selfPath) continue; // the collection itself
    final displayName = _tagText(xml, 'displayname');
    final segments = resolved.pathSegments.where((s) => s.isNotEmpty).toList();
    final name = (displayName != null && displayName.isNotEmpty)
        ? displayName
        : (segments.isEmpty ? resolved.host : segments.last);
    entries.add(WebDavEntry(
      name: name,
      url: url,
      isDirectory: isDir,
      sizeBytes: int.tryParse(_tagText(xml, 'getcontentlength') ?? ''),
      modified: _parseHttpDate(_tagText(xml, 'getlastmodified')),
      contentType: _tagText(xml, 'getcontenttype'),
    ));
  }
  entries.sort((a, b) {
    if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return entries;
}

DateTime? _parseHttpDate(String? text) {
  if (text == null || text.isEmpty) return null;
  return DateTime.tryParse(text) ?? _rfc1123(text);
}

const _months = {
  'Jan': 1,
  'Feb': 2,
  'Mar': 3,
  'Apr': 4,
  'May': 5,
  'Jun': 6,
  'Jul': 7,
  'Aug': 8,
  'Sep': 9,
  'Oct': 10,
  'Nov': 11,
  'Dec': 12,
};

DateTime? _rfc1123(String text) {
  final m =
      RegExp(r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})')
          .firstMatch(text);
  if (m == null) return null;
  final month = _months[m.group(2)];
  if (month == null) return null;
  return DateTime.utc(
    int.parse(m.group(3)!),
    month,
    int.parse(m.group(1)!),
    int.parse(m.group(4)!),
    int.parse(m.group(5)!),
    int.parse(m.group(6)!),
  );
}

/// Digest auth (RFC 7616, MD5 / MD5-sess, qop=auth or none) for
/// servers that reject Basic. Returns null when the challenge is
/// not a usable Digest challenge.
String? digestAuthHeader({
  required String challenge,
  required String method,
  required String uri,
  required String username,
  required String password,
  String? cnonce,
}) {
  if (!challenge.toLowerCase().startsWith('digest')) return null;
  final params = <String, String>{};
  for (final m in RegExp(r'(\w+)=(?:"([^"]*)"|([^,\s]+))')
      .allMatches(challenge.substring(6))) {
    params[m.group(1)!.toLowerCase()] = m.group(2) ?? m.group(3) ?? '';
  }
  final realm = params['realm'];
  final nonce = params['nonce'];
  if (realm == null || nonce == null) return null;
  final algorithm = (params['algorithm'] ?? 'MD5').toUpperCase();
  if (algorithm != 'MD5' && algorithm != 'MD5-SESS') return null;
  String md5(String input) => md5Hash(utf8.encode(input));
  var ha1 = md5('$username:$realm:$password');
  final qopOptions = (params['qop'] ?? '').split(',').map((e) => e.trim());
  final qop = qopOptions.contains('auth') ? 'auth' : null;
  final cn = cnonce ?? 'wmp';
  if (algorithm == 'MD5-SESS') ha1 = md5('$ha1:$nonce:$cn');
  final ha2 = md5('$method:$uri');
  const nc = '00000001';
  final response = qop == null
      ? md5('$ha1:$nonce:$ha2')
      : md5('$ha1:$nonce:$nc:$cn:$qop:$ha2');
  final parts = <String>[
    'username="$username"',
    'realm="$realm"',
    'nonce="$nonce"',
    'uri="$uri"',
    'response="$response"',
    if (params['opaque'] != null) 'opaque="${params['opaque']}"',
    if (qop != null) ...['qop=$qop', 'nc=$nc', 'cnonce="$cn"'],
    'algorithm=$algorithm',
  ];
  return 'Digest ${parts.join(', ')}';
}

String md5Hash(List<int> bytes) => md5.convert(bytes).toString();

const _propfindBody = '<?xml version="1.0" encoding="utf-8"?>'
    '<propfind xmlns="DAV:"><prop>'
    '<displayname/><resourcetype/><getcontentlength/>'
    '<getlastmodified/><getcontenttype/>'
    '</prop></propfind>';

/// PROPFIND client. [client] is injectable for tests.
class WebDavClient {
  WebDavClient(this.server, this.password, {http.Client? client})
      : _client = client ?? http.Client();

  final WebDavServer server;
  final String password;
  final http.Client _client;

  /// List [url] (default: the server root). Throws
  /// [WebDavException] with a plain-language kind on any failure —
  /// the UI shows it as-is instead of a raw status dump.
  Future<List<WebDavEntry>> list([String? url]) async {
    final target = url ?? server.url;
    final uri = Uri.parse(target);
    var response = await _propfind(uri, _initialAuth());
    if (response.statusCode == 401) {
      final challenge = response.headers['www-authenticate'] ?? '';
      final digest = digestAuthHeader(
        challenge: challenge,
        method: 'PROPFIND',
        uri: uri.path,
        username: server.username,
        password: password,
      );
      if (digest != null) {
        response = await _propfind(uri, digest);
      }
    }
    switch (response.statusCode) {
      case 200:
      case 207:
        return parsePropfind(response.body, requestUrl: target);
      case 401:
      case 403:
        throw WebDavException(WebDavErrorKind.auth, response.statusCode);
      case 404:
        throw WebDavException(WebDavErrorKind.notFound, response.statusCode);
      default:
        throw WebDavException(WebDavErrorKind.server, response.statusCode);
    }
  }

  /// Test-connection: listing the root is the honest check (it is
  /// exactly what browsing will do first).
  Future<void> testConnection() => list();

  String? _initialAuth() {
    if (server.username.isEmpty && password.isEmpty) return null;
    return basicAuthHeader(server.username, password);
  }

  Future<http.Response> _propfind(Uri uri, String? auth) async {
    final request = http.Request('PROPFIND', uri)
      ..headers['Depth'] = '1'
      ..headers['Content-Type'] = 'application/xml; charset=utf-8'
      ..body = _propfindBody;
    if (auth != null) request.headers['Authorization'] = auth;
    try {
      final streamed =
          await _client.send(request).timeout(const Duration(seconds: 20));
      return await http.Response.fromStream(streamed)
          .timeout(const Duration(seconds: 20));
    } on WebDavException {
      rethrow;
    } catch (e) {
      throw WebDavException(classifyWebDavNetworkError(e));
    }
  }
}

/// Classify a transport failure into a specific kind so the UI
/// can say what actually went wrong (DNS vs timeout vs other).
WebDavErrorKind classifyWebDavNetworkError(Object error) {
  final text = '$error';
  if (text.contains('Failed host lookup') ||
      text.contains('No address associated') ||
      text.contains('Name or service not known')) {
    return WebDavErrorKind.host;
  }
  if (text.contains('TimeoutException') || text.contains('timed out')) {
    return WebDavErrorKind.timeout;
  }
  return WebDavErrorKind.network;
}

/// Resolve a streaming URL through redirects before handing it to
/// the player. PikPak answers GET with a 302 to a signed CDN URL
/// on another host; libmpv/ffmpeg forwarding the Authorization
/// header across that redirect (or not following it with the
/// header set) breaks playback even though browsing works.
/// Following the redirect here lets the player open the final
/// signed URL with no auth header at all. When the server serves
/// the file directly (200/206), the original URL + headers are
/// kept. Any failure falls back to the original URL so playback
/// behaviour never gets worse than before.
Future<({String url, Map<String, String> headers})> resolveStreamUrl(
  String url,
  Map<String, String> headers, {
  http.Client? client,
}) async {
  final ownClient = client == null;
  final c = client ?? http.Client();
  try {
    var current = Uri.parse(url);
    var currentHeaders = headers;
    for (var hop = 0; hop < 6; hop++) {
      final request = http.Request('GET', current)
        ..followRedirects = false
        ..headers.addAll(currentHeaders)
        ..headers['Range'] = 'bytes=0-0';
      final streamed =
          await c.send(request).timeout(const Duration(seconds: 15));
      final status = streamed.statusCode;
      // Drain nothing: we only needed the headers. Cancelling the
      // subscription closes the connection without downloading.
      await streamed.stream.listen((_) {}).cancel();
      if (status >= 300 && status < 400) {
        final location = streamed.headers['location'];
        if (location == null || location.isEmpty) break;
        final next = current.resolve(location);
        // Never forward credentials to a different host; the
        // redirect target is expected to be self-authorising
        // (signed URL), which is exactly the PikPak shape.
        if (next.host != current.host) {
          currentHeaders = const {};
        }
        current = next;
        continue;
      }
      if (status == 200 || status == 206) {
        return (url: current.toString(), headers: currentHeaders);
      }
      break;
    }
  } catch (e, st) {
    // Fall through to the original URL below; playback may still
    // work, but if it then fails this is the first clue why.
    // CrashLog scrubs URLs, so no signed token reaches the log.
    CrashLog.recordCaught('webdav-resolve-stream', e, st);
  } finally {
    if (ownClient) c.close();
  }
  return (url: url, headers: headers);
}
