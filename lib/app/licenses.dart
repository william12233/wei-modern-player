import '../l10n.dart';

/// Third-party license notice (About page). WMP ships GPLv3 libmpv
/// on Windows, so the combined work is distributed under GPLv3;
/// the full text is in the repo LICENSE file and every component's
/// source is reachable from the links below.
String get thirdPartyLicensesText => tr(
    '\nWMP — Wei Modern Player\n本程式以 GNU General Public License v3.0 (GPLv3) 授權。\n原始碼：https://github.com/william12233/wei-modern-player\n授權全文：repo 根目錄 LICENSE\n\n第三方元件\n• libmpv / mpv（播放核心）— GPLv3（Windows 版）/ LGPLv2.1+（Android 版建置）\n  https://github.com/mpv-player/mpv\n• FFmpeg（libmpv 內含）— LGPLv2.1+ / GPLv3（依建置選項）\n  https://ffmpeg.org\n• media_kit / media_kit_video / media_kit_hdr — MIT\n  https://github.com/media-kit/media-kit\n• Flutter — BSD-3-Clause\n  https://github.com/flutter/flutter\n• ExoPlayer / AndroidX Media3（系統引擎）— Apache-2.0\n  https://github.com/androidx/media\n• 其餘 Dart/Flutter 套件（file_picker、http、crypto 等）— MIT / BSD，\n  各套件授權見 pub.dev 對應頁面。\n\nGPLv3 元件的對應原始碼可由上方連結取得；WMP 本身的完整\n原始碼即公開於 GitHub repo，release 對應的 commit 可由 tag 查得。\n');
