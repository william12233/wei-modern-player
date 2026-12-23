part of 'settings_page.dart';

extension _SettingsCategories on _SettingsPageState {
  List<Widget> _appearance(SettingsStore s) => [
        _row(
            tr('語言'),
            SegmentedButton<AppLanguage>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: AppLanguage.system, label: Text(tr('跟隨系統'))),
                ButtonSegment(value: AppLanguage.zhTw, label: Text(tr('繁體中文'))),
                ButtonSegment(value: AppLanguage.en, label: Text('English')),
              ],
              selected: {s.language},
              onSelectionChanged: (v) => s.language = v.first,
            )),
        _row(
            tr('主題'),
            SegmentedButton<AppTheme>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: AppTheme.graphite,
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      _ThemeDot(Color(0xFFB8C4CE)),
                      SizedBox(width: 6),
                      Text(tr('石墨柔和')),
                    ])),
                ButtonSegment(
                    value: AppTheme.blackGold,
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      _ThemeDot(Color(0xFFD8B36A)),
                      SizedBox(width: 6),
                      Text(tr('影院黑金')),
                    ])),
              ],
              selected: {s.theme},
              onSelectionChanged: (v) => s.theme = v.first,
            )),
        _row(
            tr('媒體庫樣式'),
            SegmentedButton<LibraryStyle>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: LibraryStyle.folder, label: Text(tr('資料夾'))),
                ButtonSegment(
                    value: LibraryStyle.poster, label: Text(tr('海報'))),
              ],
              selected: {s.libraryStyle},
              onSelectionChanged: (v) => s.libraryStyle = v.first,
            )),
        _sliderRow(
          tr('控制欄自動隱藏'),
          s.autoHideSeconds > 10
              ? tr('不隱藏')
              : trf('{0} 秒', [s.autoHideSeconds.toStringAsFixed(1)]),
          s.autoHideSeconds,
          1,
          10.5,
          (v) => s.autoHideSeconds = v,
        ),
      ];

  bool _unsupported(SettingsStore s, String key) =>
      !isSettingSupportedByEngine(key, s.playbackEngine);

  // Decode & quality: dropdown rows (name left, ? help, option right).
  List<Widget> _quality(SettingsStore s) => [
        _explainDropdownRow(
          title: tr('播放引擎'),
          value: s.playbackEngine.name,
          options: [
            ('libmpv', 'libmpv'),
            (
              'native',
              nativeEngineLabel(isAndroid: _isAndroid, isWindows: _isWindows)
            ),
          ],
          onChanged: (v) => s.playbackEngine = PlaybackEngine.values.byName(v),
          what: tr('決定影片由哪個播放核心播放。libmpv是內建的播放核心，') +
              tr('功能最完整；系統播放器是裝置內建的播放器。') +
              tr('切換後要離開播放器、重新進入才會生效，播放中不會即時切換。'),
          diff: tr('libmpv：格式支援最廣（mkv、各種字幕與音軌都行），') +
              tr('縮放演算法、HDR 映射、去色帶、補幀、字幕大小與延遲等') +
              tr('本頁與字幕頁的設定都能用。') +
              tr('系統播放器：解碼走系統硬解，') +
              tr('但只支援系統認得的格式（Windows 上 mkv／HEVC 等可能播不出來，') +
              tr('要看系統裝了什麼解碼器），而且不支援縮放演算法、HDR 映射、') +
              tr('去色帶、補幀、字幕／音軌切換、字幕延遲、截圖與 A-B 循環，') +
              tr('相關設定會標示「系統播放器不支援」。') +
              tr('倍速、音量、續播、佇列與自動下一部兩邊都能用。'),
          who: tr('一般保持 libmpv就好。想試系統播放器的解碼表現、') +
              tr('或 libmpv在某支影片有問題時，再切系統播放器試試；') +
              tr('系統播放器播不出來的格式切回 libmpv即可。'),
          perf: tr('兩邊都用硬解時效能接近。系統播放器少了畫面處理，') +
              tr('理論上更省電，但畫質調整也完全交給系統；') +
              tr('實際差異要看裝置與影片格式。'),
        ),
        if (_isWindows)
          _explainDropdownRow(
            title: tr('渲染器'),
            unsupported: _unsupported(s, 'rendererMode'),
            value: s.rendererMode.name,
            options: [
              ('standard', tr('標準')),
              ('gpuNext', 'gpu-next（D3D11）'),
              ('gpuNextVulkan', 'gpu-next + Vulkan'),
            ],
            onChanged: (v) => s.rendererMode = RendererMode.values.byName(v),
            what: tr('決定 libmpv 用哪個渲染器把畫面畫出來。Windows 預設') +
                tr('gpu-next + Vulkan（實測 4K 播放與快轉最穩）；gpu-next 是') +
                tr('mpv 新一代渲染器（libplacebo），色彩管理與 HDR 色調映射') +
                tr('更完整。切換後要離開播放器、重新進入才會生效。') +
                tr('你自己選過的設定不會被預設覆蓋。'),
            diff: tr('標準：OpenGL 經 ANGLE 畫進視窗。') +
                tr('gpu-next（D3D11）：mpv 直接畫在原生視窗，HDR 能保持') +
                tr('原始範圍；快轉瞬間可能掉幾幀。') +
                tr('gpu-next + Vulkan（預設）：同上，圖形 API 換 Vulkan，') +
                tr('相容性看顯示卡驅動。三種模式都支援雙指/Ctrl+滾輪') +
                tr('縮放與拖移平移（gpu-next 由 mpv 本身縮放）。PiP 是') +
                tr('Android 功能、Windows 本來就沒有，不受影響。') +
                tr('啟用失敗會自動改回標準並提示；實際在跑的渲染器') +
                tr('看解碼面板（點右上角硬解）或診斷資訊，播放頁不') +
                tr('常駐顯示。Android 暫不提供：目前內建 libmpv ') +
                tr('未編入 libplacebo/Vulkan，做了也只會假裝切換。'),
            who: tr('保持預設 Vulkan 就好。遇到黑畫面、掉幀變多或驅動') + tr('相容問題，切標準。'),
            perf: tr('gpu-next 的色彩處理比標準重，低階裝置可能更耗電；') +
                tr('Vulkan 在支援好的裝置上通常較省電、幀率較穩，') +
                tr('驅動不好的裝置反而可能卡頓。播放頁下方掉幀數字') +
                tr('三種渲染器都是真實統計、同一算法（快轉後短暫') +
                tr('重同步掉的幀不計），可以直接對比。'),
          ),
        _explainDropdownRow(
          title: tr('畫質預設'),
          unsupported: _unsupported(s, 'qualityPreset'),
          value: s.qualityPreset.name,
          options: [
            ('saver', tr('省電')),
            ('balanced', tr('平衡')),
            ('high', tr('高畫質')),
            ('extreme', tr('極致')),
          ],
          onChanged: (v) => s.qualityPreset = QualityPreset.values.byName(v),
          what: tr('一組打包好的畫質設定，選了之後會連帶調整下面的縮放演算法、') + tr('去色帶與補幀，之後還是可以再逐項改。'),
          diff: tr('省電：縮放最簡單、不做去色帶與補幀，最省電。') +
              tr('平衡：縮放品質與耗電取中間，一般影片夠用。') +
              tr('高畫質：用更銳利的縮放並開啟去色帶。') +
              tr('極致：在高畫質之上再開補幀，畫面處理最重。'),
          who: tr('不確定就選平衡。手機發熱、掉幀或想省電選省電；') + tr('接大螢幕看高畫質影片、裝置效能夠好，再往上選。'),
          perf: tr('越往上越吃 GPU，耗電與發熱也越高；裝置不夠力時反而會掉幀變卡。'),
        ),
        _explainDropdownRow(
          title: tr('解碼方式'),
          unsupported: _unsupported(s, 'decodeMode'),
          value: s.decodeMode,
          options: [
            ('auto', tr('自動硬解')),
            ('force', tr('強制硬解')),
            ('software', tr('軟解')),
          ],
          onChanged: (v) => s.decodeMode = v,
          what: tr('決定影片由誰解碼：硬解是交給裝置的專用解碼晶片，') + tr('軟解是交給 CPU 用軟體算。'),
          diff: tr('自動硬解：優先用硬解，行不通時自動換備援方式，最不容易出問題。') +
              tr('強制硬解：只走硬解路徑，不給備援，少數格式可能播不出來或黑畫面。') +
              tr('軟解：完全不用硬解，相容性最高，但最耗電。'),
          who: tr('一般選自動硬解就好。硬解出現花屏、綠屏或播不出來時，') + tr('先改軟解確認是不是硬解的問題。'),
          perf: tr('硬解最省電、CPU 幾乎沒負擔；軟解播高解析度或高碼率影片時') + tr('CPU 會很忙，容易發熱掉幀。'),
        ),
        _explainDropdownRow(
          title: tr('縮放演算法'),
          unsupported: _unsupported(s, 'scaleAlgo'),
          value: s.scaleAlgo,
          options: const [
            ('bilinear', 'bilinear'),
            ('spline36', 'spline36'),
            ('ewa_lanczossharp', 'ewa_lanczossharp'),
            ('ewa_lanczos', 'ewa_lanczos'),
          ],
          onChanged: (v) => s.scaleAlgo = v,
          what:
              tr('影片解析度跟螢幕不一樣時，要把畫面放大或縮小，') + tr('這個選項決定用什麼方法計算，影響銳利度與邊緣乾不乾淨。'),
          diff: tr('bilinear：最快，畫面偏柔、細節少。') +
              tr('spline36：銳利與速度平衡，日常看不出明顯缺點。') +
              tr('ewa_lanczossharp：最銳利，低解析度放大時細節保留較好。') +
              tr('ewa_lanczos：同樣是高品質放大，銳利程度比 sharp 版收斂一點。'),
          who: tr('影片解析度本來就跟螢幕接近時差別很小，選 spline36 即可。') +
              tr('常把 720p／1080p 放大到大螢幕、又在意銳利度，再選 ewa 開頭的。'),
          perf: tr('bilinear 幾乎不吃效能；ewa 系列最吃 GPU，') + tr('高解析度影片在效能弱的裝置上可能掉幀。'),
        ),
        _explainDropdownRow(
          title: tr('HDR 色調映射'),
          unsupported: _unsupported(s, 'toneMapping'),
          value: s.toneMapping,
          options: const [
            ('bt.2390', 'BT.2390'),
            ('mobius', 'Mobius'),
            ('hable', 'Hable'),
          ],
          onChanged: (v) => s.toneMapping = v,
          what: tr('HDR 影片的亮度範圍比一般螢幕能顯示的還大，') +
              tr('播放時要把過亮的部分壓回螢幕能顯示的範圍，') +
              tr('這個選項決定怎麼壓。非 HDR 影片不受影響。'),
          diff: tr('BT.2390：業界標準做法，整體亮度與顏色最自然。') +
              tr('Mobius：盡量保留亮部細節，畫面通常比較亮。') +
              tr('Hable：電影感的壓法，亮部收得比較多，畫面偏暗、對比感強。'),
          who: tr('選 BT.2390 就好。覺得 HDR 影片太暗可以試 Mobius；') +
              tr('覺得亮部太刺眼、想要電影感，試 Hable。'),
          perf: tr('三種的效能差異很小，只在播 HDR 影片時才會用到。'),
        ),
        if (_isAndroid)
          _explainSwitchRow(
            title: tr('零拷貝硬解'),
            unsupported: _unsupported(s, 'zeroCopyHwdec'),
            value: s.boolOf('zeroCopyHwdec', true),
            onChanged: (v) => s.setBool('zeroCopyHwdec', v),
            what: tr('硬解解出來的每一幀畫面，直接交給顯示晶片上螢幕，') + tr('中間不經過記憶體複製，所以叫零拷貝。'),
            diff: tr('開啟：少一次複製，播放更順、更省電，') +
                tr('行不通時會自動退回一般硬解。') +
                tr('關閉：走一般硬解路徑，畫面要多複製一次，相容性最保守。'),
            who: tr('保持開啟即可。遇到特定影片黑畫面、花屏或播不出來，') + tr('可以關掉再試一次確認。'),
            perf: tr('開啟時 CPU 與記憶體負擔較低，高解析度、高碼率影片差別較明顯。'),
          ),
        _explainSwitchRow(
          title: tr('去色帶'),
          unsupported: _unsupported(s, 'deband'),
          value: s.deband,
          onChanged: (v) => s.deband = v,
          what: tr('夜空、漸層背景這類慢慢變色的畫面，有時會一圈一圈分層，') +
              tr('像等高線一樣，這叫色帶。去色帶會把這些分層抹平。'),
          diff: tr('開啟：漸層比較平順自然，代價是畫面會稍微柔一點。') + tr('關閉：完全不處理，畫面最銳利，但色帶會原樣出現。'),
          who: tr('常看動畫、夜景或低碼率影片、又在意漸層乾淨度的人適合開啟；') + tr('沒注意到色帶問題就不用開。'),
          perf: tr('會多用一點 GPU，一般裝置負擔不大；效能吃緊、已經掉幀時先關掉。'),
        ),
        _explainSwitchRow(
          title: tr('補幀'),
          unsupported: _unsupported(s, 'interpolation'),
          value: s.interpolation,
          onChanged: (v) => s.interpolation = v,
          what: tr('把影片的幀率對齊螢幕的更新率重新取樣，') +
              tr('讓鏡頭移動的畫面看起來比較順。') +
              tr('這不是 AI 生成新畫面，只是把現有的幀混合重排。'),
          diff: tr('開啟：平移鏡頭、捲動字幕比較滑順，') +
              tr('但少數畫面可能有殘影或不自然的頓挫感。') +
              tr('關閉：照影片原本的幀率播放，最忠實原作。'),
          who: tr('看 24 幀電影覺得平移畫面一格一格跳的人可以試著開啟；') + tr('不喜歡加工過的感覺就保持關閉。'),
          perf: tr('開啟後 GPU 負擔明顯增加，也比較耗電；') + tr('裝置不夠力時反而更卡。'),
        ),
      ];

  List<Widget> _playback(SettingsStore s) => [
        _switchRow(tr('記住播放進度'), s.boolOf('rememberPos', true),
            (v) => s.setBool('rememberPos', v)),
        _switchRow(tr('記錄播放歷史'), s.recordHistory, (v) => s.recordHistory = v,
            subtitleText:
                tr('關閉後不記錄最近播放與續播位置，') + tr('也不會用舊進度續播；既有紀錄保留，可在紀錄頁清除')),
        _switchRow(tr('自動播放下一部'), s.boolOf('autoNext', false),
            (v) => s.setBool('autoNext', v)),
        if (_isAndroid)
          _switchRow(tr('音量控制系統音量'), s.boolOf('systemVolume', true),
              (v) => s.setBool('systemVolume', v))
        else
          _switchRow(tr('音量控制系統音量'), false, (_) {},
              subtitleText: tr('Windows 維持應用內音量'), enabled: false),
        if (_isAndroid) ...[
          _switchRow(tr('記住影片亮度'), s.rememberVideoBrightness,
              (v) => s.rememberVideoBrightness = v,
              subtitleText: tr('開啟：退出再進保留亮度；關閉：每次用系統亮度。滑到最低是還給系統亮度')),
          _switchRow(tr('背景播放'), s.boolOf('backgroundPlay', true), (v) {
            s.setBool('backgroundPlay', v);
            if (v) {
              OpenCoordinator.instance.requestNotificationPermission();
            }
          }),
          _switchRow(
              tr('子母畫面'), s.boolOf('pip', true), (v) => s.setBool('pip', v)),
        ],
        if (_isWindows) ...[
          _switchRow(tr('視窗永遠置頂'), s.boolOf('alwaysOnTop', false), (v) {
            s.setBool('alwaysOnTop', v);
            windowManager.setAlwaysOnTop(v);
          }),
          _switchRow(tr('拖放開啟檔案'), s.boolOf('dragDrop', true),
              (v) => s.setBool('dragDrop', v)),
          _switchRow(tr('單一實例'), s.boolOf('singleInstance', true),
              (v) => s.setBool('singleInstance', v)),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('註冊檔案關聯'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('可攜版啟動時自動註冊，點此重新註冊')),
              trailing: const Icon(Icons.link_outlined, size: 20),
              onTap: () => _registerAssociations(),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('檢查重複影片'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('選資料夾，用畫面指紋找重複與長短版；掃描過的會記住')),
              trailing: const Icon(Icons.file_copy_outlined, size: 20),
              onTap: () => pickFolderAndCheckDuplicates(context, s),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('去黑邊轉直立'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('選資料夾，批次偵測左右黑邊並輸出直立影片')),
              trailing: const Icon(Icons.crop, size: 20),
              onTap: () => pickFolderAndCropBars(context, s),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('開啟 Windows 預設應用程式設定'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('把影音格式的預設播放器選成 WMP')),
              trailing: Icon(Icons.open_in_new_outlined, size: 20),
              onTap: () =>
                  Process.start('explorer.exe', ['ms-settings:defaultapps']),
            ),
          ),
        ],
      ];

  /// Player display items: fixed elements listed locked, every
  /// other element is a switch. Turning one off removes it from
  /// the player page and the control bar closes ranks.
  List<Widget> _playerDisplay(SettingsStore s) => [
        SectionTitle(tr('固定顯示（不可關）')),
        for (final label in fixedPlayerDisplayLabels)
          _boolRow(
            title: label,
            value: true,
            onChanged: null,
            subtitleText: tr('固定'),
          ),
        SectionTitle(tr('可選擇顯示')),
        for (final item in PlayerDisplayItem.values)
          _switchRow(item.label, s.showPlayerItem(item),
              (v) => s.setShowPlayerItem(item, v)),
      ];

  List<Widget> _subtitle(SettingsStore s) => [
        _sliderRow(
            tr('字幕大小'),
            s.doubleOf('subtitleSize', 100).round().toString(),
            s.doubleOf('subtitleSize', 100),
            60,
            160,
            (v) => s.setDouble('subtitleSize', v),
            unsupported: _unsupported(s, 'subtitleSize')),
        _switchRow(tr('同名外掛字幕自動載入'), s.boolOf('autoLoadSidecarSubtitle', true),
            (v) => s.setBool('autoLoadSidecarSubtitle', v),
            unsupported: _unsupported(s, 'autoLoadSidecarSubtitle')),
        _switchRow(tr('優先繁體字幕'), s.boolOf('preferZhTw', true),
            (v) => s.setBool('preferZhTw', v),
            unsupported: _unsupported(s, 'preferZhTw')),
        _sliderRow(
            tr('字幕延遲（秒）'),
            s.doubleOf('subDelay', 0).toStringAsFixed(1),
            s.doubleOf('subDelay', 0),
            -5,
            5,
            (v) => s.setDouble('subDelay', (v * 10).round() / 10),
            unsupported: _unsupported(s, 'subDelay')),
        _sliderRow(
            tr('音訊延遲（秒）'),
            s.doubleOf('audioDelay', 0).toStringAsFixed(1),
            s.doubleOf('audioDelay', 0),
            -5,
            5,
            (v) => s.setDouble('audioDelay', (v * 10).round() / 10),
            unsupported: _unsupported(s, 'audioDelay')),
        _switchRow(tr('音量正規化'), s.boolOf('loudnorm', false),
            (v) => s.setBool('loudnorm', v),
            unsupported: _unsupported(s, 'loudnorm')),
        if (_isWindows)
          _switchRow(tr('音訊直通'), s.boolOf('passthrough', false),
              (v) => s.setBool('passthrough', v),
              unsupported: _unsupported(s, 'passthrough')),
      ];

  List<Widget> _gestures(SettingsStore s) => [
        _switchRow(tr('單擊畫面升起 / 收起控制欄'), s.boolOf('gTap', true),
            (v) => s.setBool('gTap', v)),
        _switchRow(tr('雙擊左右側快退 / 快進（正中間播放 / 暫停）'), s.boolOf('gDouble', true),
            (v) => s.setBool('gDouble', v)),
        _sliderRow(
            tr('快退 / 快進秒數'),
            trf('{0} 秒', [s.doubleOf('seekStepSeconds', 10).round()]),
            s.doubleOf('seekStepSeconds', 10),
            1,
            60,
            (v) => s.setDouble('seekStepSeconds', v.roundToDouble())),
        _switchRow(tr('左右滑動調整進度'), s.boolOf('gSeek', true),
            (v) => s.setBool('gSeek', v)),
        _switchRow(tr('上下滑動亮度 / 音量'), s.boolOf('gVolume', true),
            (v) => s.setBool('gVolume', v)),
        _switchRow(tr('長按暫時倍速'), s.boolOf('gLongPress', true),
            (v) => s.setBool('gLongPress', v)),
      ];

  List<Widget> _shortcuts(SettingsStore s) => [
        _sliderRow(
            tr('方向鍵快退 / 快進秒數'),
            trf('{0} 秒', [s.doubleOf('seekStepSeconds', 10).round()]),
            s.doubleOf('seekStepSeconds', 10),
            1,
            60,
            (v) => s.setDouble('seekStepSeconds', v.roundToDouble())),
        for (final (label, key) in [
          (tr('播放 / 暫停'), tr('空白鍵')),
          (tr('快退 / 快進'), '← →'),
          (tr('音量'), '↑ ↓'),
          (tr('全螢幕'), 'F'),
          (tr('字幕開關'), 'V'),
          (tr('解碼面板'), 'Q'),
          (tr('靜音'), 'M'),
          (tr('截圖'), 'S'),
          (tr('上一部 / 下一部'), 'P / N'),
          (tr('播放速度'), '+ / -'),
          (tr('離開全螢幕'), 'Esc'),
        ])
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              title: Text(label,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              trailing: Text(key,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
      ];
}

extension _SettingsRemote on _SettingsPageState {
  // Remote (WebDAV): master switch + server management. Turning
  // the switch off removes the remote tab from the navigation
  // completely; servers/passwords are kept.
  List<Widget> _remote(SettingsStore s) => [
        _switchRow(
          tr('顯示遠端頁面'),
          s.remoteEnabled,
          (v) => s.remoteEnabled = v,
          subtitleText: tr('關閉後底部導航不顯示遠端'),
        ),
        const RemoteServerList(),
      ];
}
