/// Settings: multi-category pages (see debugSettingsPlatformOverride).
/// Category bodies and row builders are part-file extensions on
/// the page state, split by concern.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app/design_tokens.dart';
import '../app/licenses.dart';
import '../app/navigation.dart';
import '../app/shared_widgets.dart';
import '../app/window_assoc.dart';
import '../crash_log.dart';
import '../tools/crop_page.dart';
import '../tools/duplicate_page.dart';
import '../l10n.dart';
import '../library/meta_probe.dart';
import '../path_diagnostics.dart';
import '../settings_backup.dart';
import '../settings_store.dart';
import '../update/update_dialog.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';
import '../library/video_thumb.dart';
import '../open_coordinator.dart';
import '../open_request.dart';
import '../remote/remote_settings.dart';
import '../update_service.dart';

part 'settings_categories.dart';
part 'settings_about.dart';
part 'settings_rows.dart';

void openSettings(BuildContext context, SettingsStore settings) {
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => SettingsPage(settings: settings),
  ));
}

Widget settingsButton(BuildContext context, SettingsStore settings) {
  return IconButton(
    icon: const Icon(Icons.settings_outlined, size: 20),
    onPressed: () => openSettings(context, settings),
  );
}

class _ThemeDot extends StatelessWidget {
  const _ThemeDot(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(4),
        ),
      );
}

/// Settings: multi-category pages, never one long page.
/// Platform-specific items only appear on their own platform:
/// Windows shows shortcuts / drag-drop / always-on-top / D3D11VA;
/// Android shows gestures / background play / PiP / MediaCodec.
/// Test seam for the UI self-check: render the settings pages as
/// Android ('android') or Windows ('windows') on any host, so the
/// screenshot sweep sees the rows the user sees. Null in production.
@visibleForTesting
String? debugSettingsPlatformOverride;

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool get _isAndroid =>
      debugSettingsPlatformOverride == 'android' ||
      (debugSettingsPlatformOverride == null && Platform.isAndroid);
  bool get _isWindows =>
      debugSettingsPlatformOverride == 'windows' ||
      (debugSettingsPlatformOverride == null && Platform.isWindows);
  String? _category; // null = category list (narrow layout)
  String? _forwardCategory;

  bool _navBack() {
    if (!mounted || _category == null) return false;
    setState(() {
      _forwardCategory = _category;
      _category = null;
    });
    return true;
  }

  bool _navForward() {
    if (!mounted || _forwardCategory == null || _category != null) return false;
    setState(() {
      _category = _forwardCategory;
      _forwardCategory = null;
    });
    return true;
  }

  List<(String, String)> get _categories => [
        ('appearance', tr('外觀')),
        ('quality', tr('解碼與畫質')),
        ('playback', tr('播放')),
        ('playerDisplay', tr('播放器顯示')),
        ('subtitle', tr('字幕與音訊')),
        ('keys', _isAndroid ? tr('手勢') : tr('快捷鍵')),
        ('remote', tr('遠端')),
        ('about', tr('關於')),
      ];

  @override
  Widget build(BuildContext context) {
    PageNav.onBack = _navBack;
    PageNav.onForward = _navForward;
    final narrow = widthClassOf(context) == WidthClass.compact;
    final selected = _category ?? (narrow ? null : 'appearance');
    return PopScope(
      canPop: !(narrow && selected != null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _navBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(selected == null
              ? tr('設定')
              : _categories.firstWhere((c) => c.$1 == selected).$2),
          leading: narrow && selected != null
              ? IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  onPressed: () => setState(() => _category = null),
                )
              : null,
        ),
        body: narrow
            ? (selected == null ? _categoryList() : _categoryBody(selected))
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 188,
                    child: _categoryList(selected: selected),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: _categoryBody(selected!)),
                ],
              ),
      ),
    );
  }

  Widget _categoryList({String? selected}) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final (id, label) in _categories)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            color: id == selected
                ? Theme.of(context).colorScheme.surfaceContainerHighest
                : null,
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              title: Text(label, style: TextStyle(fontSize: 14)),
              trailing: Icon(Icons.chevron_right, size: 18),
              onTap: () => setState(() => _category = id),
            ),
          ),
      ],
    );
  }

  Widget _categoryBody(String id) {
    final s = widget.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (_, __) => contentCap(ListView(
        padding: EdgeInsets.all(12),
        children: switch (id) {
          'appearance' => _appearance(s),
          'quality' => _quality(s),
          'playback' => _playback(s),
          'playerDisplay' => _playerDisplay(s),
          'subtitle' => _subtitle(s),
          'keys' => _isAndroid ? _gestures(s) : _shortcuts(s),
          'remote' => _remote(s),
          _ => _about(s),
        },
      )),
    );
  }
}
