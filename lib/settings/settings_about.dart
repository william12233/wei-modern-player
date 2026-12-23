part of 'settings_page.dart';

extension _SettingsAbout on _SettingsPageState {
  List<Widget> _about(SettingsStore s) => [
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (_, snap) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              title: Text('WMP — Wei Modern Player'),
              subtitle: Text(trf('版本 {0}', [snap.data?.version ?? '…']) +
                  '${UpdateService.isPortable ? tr(' · 可攜式') : ''}'),
            ),
          ),
        ),
        _row(
            tr('更新通道'),
            SegmentedButton<UpdateChannel>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: UpdateChannel.stable, label: Text(tr('正式版'))),
                ButtonSegment(
                    value: UpdateChannel.preview, label: Text(tr('正式＋預覽'))),
              ],
              selected: {s.updateChannel},
              onSelectionChanged: (v) => s.updateChannel = v.first,
            )),
        Card(
          key: const Key('aboutRow-restore'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('還原預設設定'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.restart_alt, size: 20),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: Text(tr('還原預設設定')),
                  content: Text(tr('所有設定回到預設，紀錄與播放進度保留。')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(tr('取消'))),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(tr('還原'))),
                  ],
                ),
              );
              if (ok == true) await s.resetPreferences();
            },
          ),
        ),
        Card(
          key: const Key('aboutRow-exportBackup'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('匯出設定備份'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.upload_file_outlined, size: 20),
            onTap: () => _exportSettingsBackup(s),
          ),
        ),
        Card(
          key: const Key('aboutRow-importBackup'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('匯入設定備份'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.file_download_outlined, size: 20),
            onTap: () => _importSettingsBackup(s),
          ),
        ),
        Card(
          key: const Key('aboutRow-diagnostics'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minTileHeight: aboutRowHeight,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            collapsedShape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text(tr('診斷資訊'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            children: [
              ListTile(
                subtitle: Text(trf('媒體資訊 完整 {0} · 部分 {1} · 失敗 {2}\n{3}\n', [
                      MetaProbe.diagComplete,
                      MetaProbe.diagPartial,
                      MetaProbe.diagFailed,
                      MetaProbe.lastDiagnostic
                    ]) +
                    trf('預覽圖 成功 {0} · 失敗 {1} · {2}\n', [
                      VideoThumb.diagOk,
                      VideoThumb.diagFailed,
                      VideoThumb.lastDiagnostic
                    ]) +
                    '${pathDiagnosticsText((k) => s.stringOf(k, ''))}'),
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined, size: 20),
                title: Text(tr('複製診斷與崩潰日誌')),
                subtitle: Text(tr('不含檔名與路徑')),
                onTap: () async {
                  final text = await CrashLog.exportText(trf(
                          '媒體資訊 完整 {0} · 部分 {1} · 失敗 {2}\n', [
                        MetaProbe.diagComplete,
                        MetaProbe.diagPartial,
                        MetaProbe.diagFailed
                      ]) +
                      trf('預覽圖 成功 {0} · 失敗 {1}\n',
                          [VideoThumb.diagOk, VideoThumb.diagFailed]) +
                      '${pathDiagnosticsText((k) => s.stringOf(k, ''))}');
                  await Clipboard.setData(ClipboardData(text: text));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr('已複製診斷與崩潰日誌'))));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.save_alt_outlined, size: 20),
                title: Text(tr('匯出診斷與崩潰日誌')),
                onTap: () async {
                  final text = await CrashLog.exportText(
                      pathDiagnosticsText((k) => s.stringOf(k, '')));
                  final dir = await getDownloadsDirectory() ??
                      await getApplicationDocumentsDirectory();
                  final stamp = DateTime.now()
                      .toIso8601String()
                      .replaceAll(RegExp(r'[:.]'), '-')
                      .substring(0, 19);
                  final file = File('${dir.path}/WMP-diagnostics-$stamp.txt');
                  await file.writeAsString(text);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(trf('已匯出：{0}', [file.path]))));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, size: 20),
                title: Text(tr('清除崩潰日誌')),
                onTap: () async {
                  await CrashLog.clear();
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(tr('崩潰日誌已清除'))));
                  }
                },
              ),
            ],
          ),
        ),
        Card(
          key: const Key('aboutRow-checkUpdate'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('檢查更新'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.system_update_outlined, size: 20),
            onTap: () => _checkUpdate(s),
          ),
        ),
        Card(
          key: const Key('aboutRow-licenses'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('授權與第三方元件'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.description_outlined, size: 20),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(tr('授權與第三方元件')),
                content: SingleChildScrollView(
                  child: Text(thirdPartyLicensesText,
                      style: TextStyle(fontSize: 12.5, height: 1.5)),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('關閉'))),
                ],
              ),
            ),
          ),
        ),
      ];

  /// Portable build has no installer to write registry keys, so
  /// register the same ProgIds/Capabilities under HKCU (no admin).
  Future<void> _registerAssociations() async {
    final ok = await registerWindowsAssociations();
    if (ok) {
      widget.settings.setString('assocRegisteredExe',
          windowsAssociationMarker(Platform.resolvedExecutable));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(ok ? tr('已註冊，右鍵「開啟方式」或「預設應用程式」可選 WMP') : tr('註冊失敗，請重試'))));
  }

  Future<void> _checkUpdate(SettingsStore s) => showUpdateDialog(context, s);

  void _backupSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _exportSettingsBackup(SettingsStore s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('匯出設定備份')),
        content: Text(tr('只含設定，不含紀錄與檔案路徑')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('匯出'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .substring(0, 19);
      final uri = await FilePicker.saveFile(
        fileName: 'WMP-settings-$stamp.json',
        bytes: Uint8List.fromList(utf8.encode(s.exportSettingsBackup())),
        mimeType: 'application/json',
      );
      if (uri != null) _backupSnack(tr('設定備份已匯出'));
    } catch (e, st) {
      CrashLog.recordCaught('settings backup export', e, st);
      _backupSnack(tr('匯出失敗，請重試'));
    }
  }

  Future<void> _importSettingsBackup(SettingsStore s) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
    } catch (e, st) {
      CrashLog.recordCaught('settings backup pick', e, st);
      _backupSnack(tr('讀不到這個檔案'));
      return;
    }
    final file = files.firstOrNull;
    if (file == null || !mounted) return;
    final ParsedSettingsBackup backup;
    try {
      backup = parseSettingsBackup(utf8.decode(await file.readAsBytes()));
    } on SettingsBackupException catch (e, st) {
      CrashLog.recordCaught('settings backup parse', e, st);
      _backupSnack(switch (e.error) {
        BackupError.notJson || BackupError.notBackup => tr('這不是 WMP 設定備份檔'),
        BackupError.versionTooNew => tr('備份版本太新，請先更新 WMP'),
        BackupError.invalidValue => tr('備份內容有誤，未套用'),
      });
      return;
    } catch (e, st) {
      CrashLog.recordCaught('settings backup read', e, st);
      _backupSnack(tr('讀不到這個檔案'));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('匯入設定備份')),
        content: Text(tr('目前設定會被備份取代，紀錄與播放進度保留。')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('匯入'))),
        ],
      ),
    );
    if (ok != true) return;
    await s.importSettingsBackup(backup);
    _backupSnack(tr('設定已匯入，立即生效；播放引擎與渲染器下次進入播放器生效。'));
  }
}
