/// Remote (WebDAV) video thumbnail: a real frame grabbed from
/// the stream by libmpv (see VideoThumb), cached on disk.
///
/// The cache key is a hash of the stable identity (server +
/// path + size + modified), never the signed CDN URL — that
/// changes on every resolve and must not leak into filenames.
/// Redirect resolution happens inside VideoThumb at grab time,
/// so a thumbnail queued behind others still resolves a fresh
/// signed URL when its turn comes. Failure shows the same
/// honest placeholder as local thumbnails, never a fake frame.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../library/video_thumb.dart';
import 'webdav_client.dart';

/// Stable disk-cache key for a remote entry's thumbnail.
/// Changes when the file is replaced (size/modified differ);
/// contains no URL, username or password.
String remoteThumbCacheKey({
  required String serverId,
  required WebDavEntry entry,
}) =>
    md5Hash(utf8.encode('webdav-thumb:$serverId:${entry.url}'
        '|${entry.sizeBytes ?? ''}'
        '|${entry.modified?.millisecondsSinceEpoch ?? ''}'));

class RemoteThumb extends StatelessWidget {
  const RemoteThumb({
    super.key,
    required this.serverId,
    required this.entry,
    required this.httpHeaders,
    this.radius = 10,
  });

  final String serverId;
  final WebDavEntry entry;

  /// Streaming auth for the origin URL, in memory only.
  final Map<String, String> httpHeaders;
  final double radius;

  @override
  Widget build(BuildContext context) => VideoThumb(
        path: entry.url,
        httpHeaders: httpHeaders,
        cacheKey: remoteThumbCacheKey(serverId: serverId, entry: entry),
        radius: radius,
      );
}
