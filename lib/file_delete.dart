import 'dart:io';

import 'package:flutter/services.dart';
import 'l10n.dart';

/// Result of deleting a media file from the device.
class FileDeleteResult {
  const FileDeleteResult(this.deleted, [this.reason]);

  final bool deleted;

  /// Plain-language failure reason; null when [deleted].
  /// 'cancelled' when the user declined the system dialog.
  final String? reason;
}

const _channel = MethodChannel('wmp/open');

/// Delete the file at [path] for real (file-manager style).
///
/// Android: scoped storage means a plain File.delete usually fails
/// for media owned by other apps, so this goes through MediaStore
/// (createDeleteRequest on API 30+, which shows the system
/// confirmation) in the native layer. Windows/desktop: File.delete.
/// Never reports success unless the file is actually gone.
Future<FileDeleteResult> deleteMediaFile(String path,
    {MethodChannel channel = _channel, bool? isAndroid}) async {
  if (isAndroid ?? Platform.isAndroid) {
    try {
      final r = await channel
          .invokeMapMethod<String, Object?>('deleteMediaFile', {'path': path});
      if (r == null) return FileDeleteResult(false, tr('刪除失敗'));
      final deleted = r['deleted'] == true;
      // Native returns a code; the display text is localized here.
      final reason = switch (r['reason'] as String?) {
        'no_record' => tr('找不到這個檔案的系統紀錄，無法刪除'),
        'confirm_failed' => tr('無法開啟系統刪除確認'),
        'still_exists' => tr('刪除失敗，檔案還在'),
        'cancelled' => 'cancelled',
        final other => other,
      };
      return FileDeleteResult(deleted, reason);
    } on PlatformException catch (e) {
      return FileDeleteResult(false, e.message ?? tr('刪除失敗'));
    } on MissingPluginException {
      return FileDeleteResult(false, tr('此版本不支援刪除檔案'));
    }
  }
  try {
    final file = File(path);
    if (!await file.exists()) {
      return FileDeleteResult(false, tr('檔案不存在'));
    }
    await file.delete();
    if (await file.exists()) {
      return FileDeleteResult(false, tr('刪除失敗，檔案還在'));
    }
    return const FileDeleteResult(true);
  } on FileSystemException catch (e) {
    return FileDeleteResult(
        false, trf('刪除失敗：{0}', [e.osError?.message ?? e.message]));
  }
}
