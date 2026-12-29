#!/usr/bin/env python3
"""Patch the flutter-create generated platform folders for WMP.

Run by CI after `flutter create --platforms=android,windows .`:
- Android: applicationId, arm64-v8a only, release signing from
  android/key.properties (written by CI from secrets), install/media
  permissions, VIEW/SEND intent-filters so other apps (file managers,
  gallery, browsers, chat share sheets) can open media in WMP, a
  custom MainActivity that resolves content:// URIs (real path ->
  fd:// -> cache copy fallback), and a media-session + foreground
  service for background playback notification controls.
- Windows: product name, discrete-GPU exports, foreground
  activation channel (wmp/window bringToFront). File associations are
  registered by installer/wmp.iss (installed) or from Settings
  (portable, HKCU); single-instance forwarding lives in Dart.

Signing rule (overlay updates): stable AND preview builds are signed
with the same formal keystore. Only local `flutter run` debug builds
use the debug key, and those cannot overlay a formally signed build.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_ID = "com.wei.modernplayer"

# Keep in sync with lib/open_request.dart (a unit test cross-checks
# the installer and this file against the Dart lists).
VIDEO_EXTS = [
    "mp4", "mkv", "avi", "mov", "webm", "ts", "m2ts", "mts", "wmv",
    "flv", "mpg", "mpeg", "m4v", "3gp", "3g2", "rmvb", "rm", "vob",
    "ogv", "f4v", "asf", "divx", "m2v", "mp2", "mpv", "qt", "amv", "mxf",
]
AUDIO_EXTS = [
    "mp3", "flac", "wav", "aac", "ogg", "oga", "opus", "m4a", "wma",
    "ape", "aif", "aiff", "mid", "midi", "mka", "ac3", "dts", "eac3",
    "mp2a", "ra", "wv", "tta", "dsf", "dff",
]


def _intent_filters() -> str:
    """VIEW/SEND filters. Separate <intent-filter> per scheme+mime
    pair: Android merges <data> attributes within one filter, so a
    combined filter would claim unintended combinations."""
    def view(schemes, mime=None, patterns=None):
        lines = [
            '            <intent-filter>',
            '                <action android:name="android.intent.action.VIEW" />',
            '                <category android:name="android.intent.category.DEFAULT" />',
            '                <category android:name="android.intent.category.BROWSABLE" />',
        ]
        for scheme in schemes:
            if mime:
                lines.append(
                    f'                <data android:scheme="{scheme}" '
                    f'android:mimeType="{mime}" />')
            elif patterns:
                for ext in patterns:
                    lines.append(
                        f'                <data android:scheme="{scheme}" '
                        f'android:host="*" '
                        f'android:pathPattern=".*\\.{ext}" />')
            else:
                lines.append(
                    f'                <data android:scheme="{scheme}" />')
        lines.append('            </intent-filter>')
        return "\n".join(lines)

    def send(action, mime):
        return "\n".join([
            '            <intent-filter>',
            f'                <action android:name="{action}" />',
            '                <category android:name="android.intent.category.DEFAULT" />',
            f'                <data android:mimeType="{mime}" />',
            '            </intent-filter>',
        ])

    stream_exts = ["mp4", "mkv", "webm", "mov", "m3u8", "mpd", "ts",
                   "mp3", "flac", "m4a", "aac", "ogg", "opus"]
    filters = [
        view(["content", "file"], "video/*"),
        view(["content", "file"], "audio/*"),
        view(["content"], "application/x-matroska"),
        view(["http", "https"], "video/*"),
        view(["http", "https"], "audio/*"),
        view(["http", "https"], patterns=stream_exts),
        send("android.intent.action.SEND", "video/*"),
        send("android.intent.action.SEND", "audio/*"),
        # Browser/chat "share link": Dart extracts the stream URL and
        # ignores plain text without one.
        send("android.intent.action.SEND", "text/plain"),
        send("android.intent.action.SEND_MULTIPLE", "video/*"),
        send("android.intent.action.SEND_MULTIPLE", "audio/*"),
    ]
    return "\n" + "\n".join(filters) + "\n        "


MAIN_ACTIVITY_KOTLIN = r'''

package __PACKAGE__

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.view.OrientationEventListener
import android.provider.MediaStore
import android.provider.Settings
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * WMP main activity (generated by tool/patch_platforms.py).
 *
 * - Other apps open media here via VIEW / SEND / SEND_MULTIPLE
 *   (intent-filters in the manifest). Cold start: Dart asks for
 *   getInitialOpenRequest once. Hot start: onNewIntent pushes
 *   onOpenRequest (launchMode singleTop, so no second activity).
 * - content:// resolution for libmpv, in order:
 *   1. real filesystem path (MediaStore _data) when readable;
 *   2. fd://<detached fd> from openFileDescriptor (no copy, seekable
 *      for regular files; ownership passes to libmpv);
 *   3. explicit copy to cache (mode=copy) — Dart falls back to this
 *      automatically if fd playback errors, with progress events.
 * - Media session + foreground-service notification for background
 *   playback controls; audio-focus loss pauses/ducks via Dart.
 */
open class MainActivity : FlutterActivity() {
    private var openChannel: MethodChannel? = null
    private var progressSink: EventChannel.EventSink? = null
    private var initialRequest: Map<String, Any?>? = null
    private var mediaSession: MediaSession? = null
    private var receiverRegistered = false
    private var audioFocusRequest: AudioFocusRequest? = null
    private var audioFocusHeld = false
    private var foregroundServiceStarted = false
    private var pendingDeleteResult: MethodChannel.Result? = null
    private var orientationListener: OrientationEventListener? = null
    private var orientationRelease: Runnable? = null

    // ONE listener for the activity's lifetime. preview.28 created a
    // new listener on every media-session update and re-requested
    // focus with it; Android then delivered AUDIOFOCUS_LOSS to the
    // previous listener, whose callback paused playback seconds in.
    private val audioFocusListener =
        AudioManager.OnAudioFocusChangeListener { change ->
            when (change) {
                AudioManager.AUDIOFOCUS_LOSS -> {
                    audioFocusHeld = false
                    openChannel?.invokeMethod("mediaControl", "pause")
                }
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT ->
                    openChannel?.invokeMethod("mediaControl", "pauseTransient")
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK ->
                    openChannel?.invokeMethod("mediaControl", "duck")
                AudioManager.AUDIOFOCUS_GAIN -> {
                    audioFocusHeld = true
                    openChannel?.invokeMethod("mediaControl", "unduck")
                }
            }
        }
    private val mainHandler = Handler(Looper.getMainLooper())

    private val mediaReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val cmd = intent.getStringExtra("cmd") ?: return
            openChannel?.invokeMethod("mediaControl", cmd)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        openChannel = MethodChannel(messenger, "wmp/open").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialOpenRequest" -> {
                        result.success(initialRequest)
                        initialRequest = null
                    }
                    "prepareContent" -> {
                        val uri = call.argument<String>("uri")
                        val mode = call.argument<String>("mode") ?: "auto"
                        if (uri == null) {
                            result.error("bad_args", "uri missing", null)
                        } else {
                            prepareContent(uri, mode, result)
                        }
                    }
                    "updateMediaSession" -> {
                        result.success(
                            updateMediaSession(call.arguments as? Map<*, *>))
                    }
                    "stopMediaSession" -> {
                        stopMediaSession()
                        result.success(null)
                    }
                    "finish" -> {
                        // Player-only mode: stop the media session /
                        // foreground service first (a stale service
                        // kept the process and notification alive
                        // across rapid external reopens), then
                        // remove the whole player task so Android
                        // returns to the source app.
                        stopMediaSession()
                        finishAndRemoveTask()
                        result.success(null)
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(
                                Manifest.permission.POST_NOTIFICATIONS
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                1002
                            )
                        }
                        result.success(null)
                    }
                    "deleteMediaFile" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("bad_args", "path missing", null)
                        } else {
                            deleteMediaFile(path, result)
                        }
                    }
                    "externalStorageRoot" -> result.success(
                        Environment.getExternalStorageDirectory()
                            ?.absolutePath)
                    "getSystemVolume" -> result.success(systemVolumeMap())
                    "setSystemVolume" -> {
                        val percent =
                            (call.argument<Number>("percent"))?.toDouble()
                        if (percent == null) {
                            result.error("bad_args", "percent missing", null)
                        } else {
                            result.success(setSystemVolume(percent))
                        }
                    }
                    "nudgeOrientation" -> {
                        val landscape =
                            call.argument<Boolean>("landscape") ?: true
                        nudgeOrientation(landscape)
                        result.success(null)
                    }
                    "releaseOrientation" -> {
                        releaseOrientation()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        EventChannel(messenger, "wmp/open_progress").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, sink: EventChannel.EventSink) {
                    progressSink = sink
                }
                override fun onCancel(args: Any?) {
                    progressSink = null
                }
            }
        )
        initialRequest = intentToMap(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val map = intentToMap(intent)
        val uris = map["uris"] as? List<*>
        val text = map["text"] as? String
        if ((uris != null && uris.isNotEmpty()) || !text.isNullOrEmpty()) {
            openChannel?.invokeMethod("onOpenRequest", map)
        }
    }

    // ---- delete media file (file-manager style) ----
    // Scoped storage: plain File.delete fails for other apps' media,
    // so go through MediaStore. API 30+ createDeleteRequest shows
    // the system confirmation; the result arrives in
    // onActivityResult. Never claim success unless actually gone.
    private fun deleteMediaFile(path: String, result: MethodChannel.Result) {
        val uri = findMediaUri(path)
        if (uri == null) {
            val f = File(path)
            val ok = try { f.delete() } catch (_: Exception) { false }
            if (ok && !f.exists()) {
                result.success(mapOf("deleted" to true))
            } else {
                result.success(mapOf(
                    "deleted" to false,
                    "reason" to "no_record"))
            }
            return
        }
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                val pending = MediaStore.createDeleteRequest(
                    contentResolver, listOf(uri))
                pendingDeleteResult = result
                startIntentSenderForResult(
                    pending.intentSender, 1003, null, 0, 0, 0)
            } catch (e: IntentSender.SendIntentException) {
                pendingDeleteResult = null
                result.success(mapOf(
                    "deleted" to false, "reason" to "confirm_failed"))
            }
        } else {
            val rows = try {
                contentResolver.delete(uri, null, null)
            } catch (_: Exception) { 0 }
            if (rows > 0 && !File(path).exists()) {
                result.success(mapOf("deleted" to true))
            } else {
                result.success(mapOf(
                    "deleted" to false, "reason" to "still_exists"))
            }
        }
    }

    private fun findMediaUri(path: String): Uri? {
        val collections = listOf(
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Files.getContentUri("external")
        )
        for (collection in collections) {
            try {
                contentResolver.query(
                    collection,
                    arrayOf(MediaStore.MediaColumns._ID),
                    MediaStore.MediaColumns.DATA + "=?",
                    arrayOf(path), null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val id = cursor.getLong(0)
                        return Uri.withAppendedPath(collection, id.toString())
                    }
                }
            } catch (_: Exception) {
                // Try the next collection.
            }
        }
        return null
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(
        requestCode: Int, resultCode: Int, data: Intent?
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 1003) {
            val result = pendingDeleteResult
            pendingDeleteResult = null
            if (resultCode == RESULT_OK) {
                result?.success(mapOf("deleted" to true))
            } else {
                result?.success(mapOf(
                    "deleted" to false, "reason" to "cancelled"))
            }
        }
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            try { unregisterReceiver(mediaReceiver) } catch (_: Exception) {}
            receiverRegistered = false
        }
        // Dart dispose is not guaranteed to run before the activity
        // is destroyed; never leave the foreground service or its
        // notification behind for the next external open.
        cancelOrientationNudge()
        stopMediaSession()
        mediaSession?.release()
        mediaSession = null
        abandonAudioFocus()
        super.onDestroy()
    }

    // ---- orientation nudge (auto-rotate, never a lock) ----
    //
    // Turn the screen to the video's orientation and hold that
    // orientation class (either side) until the device itself
    // is physically held that way AND the system auto-rotate
    // is on; only then release to FULL_USER, so the user can
    // rotate away freely afterwards. There is deliberately no
    // timeout release: the old 4s timeout handed control back
    // while the phone was still held portrait (or the system
    // rotation was locked portrait), so the screen snapped
    // back to portrait a few seconds in — a tap around then
    // looked like the tap undid the rotation. Dart releases
    // explicitly on player exit / setting off / queue change
    // to the other orientation.

    private fun nudgeOrientation(landscape: Boolean) {
        cancelOrientationNudge()
        requestedOrientation = if (landscape) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        }
        val listener = object : OrientationEventListener(this) {
            override fun onOrientationChanged(degrees: Int) {
                if (degrees == ORIENTATION_UNKNOWN) return
                val physicalLandscape =
                    degrees in 45..134 || degrees in 225..314
                if (physicalLandscape != landscape) {
                    // Device turned away again before the settle
                    // elapsed; the pending release must not fire.
                    cancelOrientationRelease()
                } else if (systemAutoRotateOn()) {
                    // User turned the device to match and the
                    // sensor is allowed to keep it there; release
                    // after the rotation animation settles. With
                    // the system rotation locked, FULL_USER would
                    // snap straight back to the locked direction,
                    // so keep holding the class instead.
                    scheduleOrientationRelease(700)
                } else {
                    cancelOrientationRelease()
                }
            }
        }
        if (listener.canDetectOrientation()) {
            orientationListener = listener
            listener.enable()
        }
    }

    private fun systemAutoRotateOn(): Boolean = try {
        Settings.System.getInt(
            contentResolver,
            Settings.System.ACCELEROMETER_ROTATION, 1) == 1
    } catch (_: Exception) {
        true
    }

    private fun scheduleOrientationRelease(delayMs: Long) {
        orientationRelease?.let { mainHandler.removeCallbacks(it) }
        val release = Runnable { releaseOrientation() }
        orientationRelease = release
        mainHandler.postDelayed(release, delayMs)
    }

    private fun cancelOrientationRelease() {
        orientationRelease?.let { mainHandler.removeCallbacks(it) }
        orientationRelease = null
    }

    private fun cancelOrientationNudge() {
        cancelOrientationRelease()
        orientationListener?.disable()
        orientationListener = null
    }

    private fun releaseOrientation() {
        cancelOrientationNudge()
        // Full user/sensor control in every direction (respects
        // the system auto-rotate lock setting).
        requestedOrientation =
            ActivityInfo.SCREEN_ORIENTATION_FULL_USER
    }

    // ---- intent -> Dart map ----

    private fun intentToMap(intent: Intent?): Map<String, Any?> {
        if (intent == null) return emptyMap()
        val uris = mutableListOf<String>()
        intent.data?.let { uris.add(it.toString()) }
        val clip = intent.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let {
                    val s = it.toString()
                    if (!uris.contains(s)) uris.add(s)
                }
            }
        }
        @Suppress("DEPRECATION")
        val stream: Uri? = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        stream?.let {
            val s = it.toString()
            if (!uris.contains(s)) uris.add(s)
        }
        if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            @Suppress("DEPRECATION")
            val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(
                    Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            list?.forEach {
                val s = it.toString()
                if (!uris.contains(s)) uris.add(s)
            }
        }
        // Persist read permission when the sender granted it, so
        // resume/history can reopen the same content:// later.
        val flags = intent.flags
        if (flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0) {
            for (s in uris) {
                try {
                    contentResolver.takePersistableUriPermission(
                        Uri.parse(s), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: Exception) {
                    // Not persistable (most VIEW grants): the fd/copy
                    // path below still works for this session.
                }
            }
        }
        val names = mutableMapOf<String, String>()
        val sizes = mutableMapOf<String, Long>()
        for (s in uris) {
            if (!s.startsWith("content://")) continue
            queryNameSize(Uri.parse(s))?.let { (name, size) ->
                if (name != null) names[s] = name
                if (size != null) sizes[s] = size
            }
        }
        return mapOf(
            "action" to intent.action,
            "uris" to uris,
            "mimeType" to intent.type,
            "displayNames" to names,
            "sizes" to sizes,
            "text" to intent.getStringExtra(Intent.EXTRA_TEXT)
        )
    }

    private fun queryNameSize(uri: Uri): Pair<String?, Long?>? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null, null, null
            )?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                    cursor.getString(nameIdx)
                } else null
                val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    cursor.getLong(sizeIdx)
                } else null
                name to size
            }
        } catch (_: Exception) {
            null
        }
    }

    // ---- content:// preparation ----

    private fun prepareContent(
        uriString: String,
        mode: String,
        result: MethodChannel.Result
    ) {
        val uri = Uri.parse(uriString)
        if (mode == "copy") {
            copyToCache(uri, result)
            return
        }
        // 1) Real path, when the provider exposes one we can read.
        try {
            contentResolver.query(
                uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                    if (idx >= 0 && !cursor.isNull(idx)) {
                        val path = cursor.getString(idx)
                        if (path != null && File(path).canRead()) {
                            result.success(
                                mapOf("kind" to "file", "source" to path))
                            return
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Fall through to fd.
        }
        // 2) Detached fd for libmpv (fd://). No copy, seekable.
        try {
            val pfd = contentResolver.openFileDescriptor(uri, "r")
            if (pfd != null) {
                val fd = pfd.detachFd()
                result.success(mapOf("kind" to "fd", "source" to "fd://$fd"))
                return
            }
        } catch (_: Exception) {
            // Fall through to copy.
        }
        // 3) Last resort: copy.
        copyToCache(uri, result)
    }

    private fun copyToCache(uri: Uri, result: MethodChannel.Result) {
        Thread {
            try {
                val (name, size) = queryNameSize(uri) ?: (null to null)
                val safeName = (name ?: "media")
                    .replace(Regex("[^A-Za-z0-9._\\-\\u4e00-\\u9fff]"), "_")
                val dir = File(cacheDir, "incoming").apply { mkdirs() }
                // Cache copies are a fallback, not storage: drop
                // stale ones so repeated external opens cannot grow
                // the cache without bound.
                val staleBefore = System.currentTimeMillis() - 86_400_000L
                dir.listFiles()?.forEach { f ->
                    if (f.name != safeName && f.lastModified() < staleBefore) {
                        try { f.delete() } catch (_: Exception) {}
                    }
                }
                val dest = File(dir, safeName)
                if (dest.exists() && size != null && dest.length() == size) {
                    mainHandler.post {
                        result.success(
                            mapOf("kind" to "file", "source" to dest.absolutePath))
                    }
                    return@Thread
                }
                val input = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("cannot open source")
                var copied = 0L
                input.use { ins ->
                    FileOutputStream(dest).use { out ->
                        val buffer = ByteArray(1024 * 1024)
                        while (true) {
                            val read = ins.read(buffer)
                            if (read < 0) break
                            out.write(buffer, 0, read)
                            copied += read
                            val snapshot = copied
                            mainHandler.post {
                                progressSink?.success(
                                    mapOf("copied" to snapshot, "total" to size))
                            }
                        }
                    }
                }
                mainHandler.post {
                    result.success(
                        mapOf("kind" to "file", "source" to dest.absolutePath))
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("copy_failed", e.message, null)
                }
            }
        }.start()
    }

    // ---- media session / notification / audio focus ----

    private fun ensureMediaSession(): MediaSession {
        mediaSession?.let { return it }
        val session = MediaSession(this, "WMP")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() { openChannel?.invokeMethod("mediaControl", "play") }
            override fun onPause() { openChannel?.invokeMethod("mediaControl", "pause") }
            override fun onSkipToNext() { openChannel?.invokeMethod("mediaControl", "next") }
            override fun onSkipToPrevious() { openChannel?.invokeMethod("mediaControl", "prev") }
            override fun onSeekTo(pos: Long) {
                openChannel?.invokeMethod("mediaControl", "seek:$pos")
            }
            override fun onStop() { openChannel?.invokeMethod("mediaControl", "pause") }
        })
        session.isActive = true
        mediaSession = session
        if (!receiverRegistered) {
            val filter = IntentFilter("wmp.MEDIA_ACTION")
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(mediaReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(mediaReceiver, filter)
            }
            receiverRegistered = true
        }
        return session
    }

    private fun actionIntent(cmd: String, requestCode: Int): PendingIntent {
        val intent = Intent("wmp.MEDIA_ACTION").apply {
            setPackage(packageName)
            putExtra("cmd", cmd)
        }
        return PendingIntent.getBroadcast(
            this, requestCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    // System media volume (STREAM_MUSIC) for the player's volume
    // controls. No FLAG_SHOW_UI: the player shows its own hint.
    private fun systemVolumeMap(): Map<String, Int> {
        val manager = getSystemService(AudioManager::class.java)
            ?: return mapOf("index" to 0, "max" to 0)
        return mapOf(
            "index" to manager.getStreamVolume(AudioManager.STREAM_MUSIC),
            "max" to manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC),
        )
    }

    private fun setSystemVolume(percent: Double): Map<String, Int> {
        val manager = getSystemService(AudioManager::class.java)
            ?: return mapOf("index" to 0, "max" to 0)
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val index = Math.round(percent.coerceIn(0.0, 100.0) / 100.0 * max)
            .toInt().coerceIn(0, max)
        manager.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
        return systemVolumeMap()
    }

    private fun mediaSessionStatus(error: String? = null): Map<String, Any> {
        val permission = Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        return mapOf(
            "sessionActive" to (mediaSession?.isActive == true),
            "foregroundService" to foregroundServiceStarted,
            "notificationPermission" to permission,
            "error" to (error ?: "")
        )
    }

    private fun updateMediaSession(args: Map<*, *>?): Map<String, Any> {
        if (args == null) return mediaSessionStatus("no args")
        val title = args["title"] as? String ?: "WMP"
        val playing = args["playing"] as? Boolean ?: false
        val positionMs = (args["positionMs"] as? Number)?.toLong() ?: 0L
        val durationMs = (args["durationMs"] as? Number)?.toLong() ?: 0L
        val hasNext = args["hasNext"] as? Boolean ?: false
        val hasPrev = args["hasPrev"] as? Boolean ?: false
        // Notification text is localized in Dart (app language
        // setting) and passed in; native holds no display strings.
        val labels = args["labels"] as? Map<*, *> ?: emptyMap<String, String>()
        fun label(key: String) = labels[key] as? String ?: key
        val session = ensureMediaSession()
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
                .build()
        )
        val actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_SEEK_TO or
            (if (hasNext) PlaybackState.ACTION_SKIP_TO_NEXT else 0L) or
            (if (hasPrev) PlaybackState.ACTION_SKIP_TO_PREVIOUS else 0L)
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING
                    else PlaybackState.STATE_PAUSED,
                    positionMs, if (playing) 1.0f else 0.0f
                )
                .build()
        )
        if (playing) requestAudioFocus()

        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(
                    "wmp_playback", label("channel"),
                    NotificationManager.IMPORTANCE_LOW
                )
            )
        }
        val contentIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, this@MainActivity.javaClass).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, "wmp_playback")
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        builder
            .setContentTitle(title)
            .setContentText(if (playing) label("playing") else label("paused"))
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentIntent(contentIntent)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(playing)
        var actionCount = 0
        if (hasPrev) {
            builder.addAction(
                android.R.drawable.ic_media_previous, label("prev"),
                actionIntent("prev", 1))
            actionCount++
        }
        builder.addAction(
            if (playing) android.R.drawable.ic_media_pause
            else android.R.drawable.ic_media_play,
            if (playing) label("pause") else label("play"),
            actionIntent(if (playing) "pause" else "play", 2))
        actionCount++
        if (hasNext) {
            builder.addAction(
                android.R.drawable.ic_media_next, label("next"),
                actionIntent("next", 3))
            actionCount++
        }
        builder.setStyle(
            Notification.MediaStyle()
                .setMediaSession(session.sessionToken)
                .setShowActionsInCompactView(
                    *IntArray(actionCount) { it })
        )
        val notification = builder.build()
        PlaybackService.pendingNotification = notification
        if (foregroundServiceStarted) {
            // Already running: just refresh the notification instead
            // of restarting the service on every position update.
            manager.notify(1001, notification)
            return mediaSessionStatus()
        }
        val serviceIntent = Intent(this, PlaybackService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                startForegroundService(serviceIntent)
            } else {
                startService(serviceIntent)
            }
            foregroundServiceStarted = true
        } catch (e: Exception) {
            // Foreground-service start can be refused from background
            // on newer Android; the notification still shows. The
            // failure is reported in diagnostics, not swallowed.
            manager.notify(1001, notification)
            return mediaSessionStatus("foreground service: ${e.message}")
        }
        return mediaSessionStatus()
    }

    private fun stopMediaSession() {
        foregroundServiceStarted = false
        PlaybackService.pendingNotification = null
        try { stopService(Intent(this, PlaybackService::class.java)) }
        catch (_: Exception) {}
        getSystemService(NotificationManager::class.java).cancel(1001)
        mediaSession?.isActive = false
        abandonAudioFocus()
    }

    private fun requestAudioFocus() {
        if (audioFocusHeld) return
        val manager = getSystemService(AudioManager::class.java) ?: return
        val result = if (Build.VERSION.SDK_INT >= 26) {
            val request = AudioFocusRequest.Builder(
                AudioManager.AUDIOFOCUS_GAIN
            )
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build()
                )
                .setOnAudioFocusChangeListener(audioFocusListener)
                .build()
            audioFocusRequest = request
            manager.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            manager.requestAudioFocus(
                audioFocusListener, AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN)
        }
        audioFocusHeld = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonAudioFocus() {
        audioFocusHeld = false
        val manager = getSystemService(AudioManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            audioFocusRequest?.let { manager.abandonAudioFocusRequest(it) }
            audioFocusRequest = null
        }
    }
}

/**
 * Player-only activity for external VIEW/SEND opens. Separate task
 * (own taskAffinity) + excludeFromRecents: back/close finishes this
 * task and Android returns to the source app (file manager/gallery)
 * at the page the user left, whether or not a library session is
 * sitting in the background — that session is never touched.
 * Trade-off: the player task does not appear in Recents; return
 * during background playback is via the notification.
 */
class PlayerActivity : MainActivity()

/** Foreground service that keeps background playback alive. The
 *  notification is built by MainActivity (it owns the media session)
 *  and handed over through [pendingNotification]. */
class PlaybackService : Service() {
    companion object {
        var pendingNotification: Notification? = null
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int
    ): Int {
        val notification = pendingNotification ?: run {
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(this, "wmp_playback")
            } else {
                @Suppress("DEPRECATION") Notification.Builder(this)
            }
            builder
                .setContentTitle("WMP")
                .setSmallIcon(android.R.drawable.ic_media_play)
                .build()
        }
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                1001, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(1001, notification)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION") stopForeground(true)
        }
        super.onDestroy()
    }
}
'''


def patch_android() -> None:
    if not (ROOT / "android").exists():
        print("android folder absent, skipped")
        return
    gradle = ROOT / "android/app/build.gradle.kts"
    if not gradle.exists():
        gradle = ROOT / "android/app/build.gradle"
    text = gradle.read_text(encoding="utf-8")
    kotlin = gradle.suffix == ".kts"

    # applicationId
    text = re.sub(r'applicationId\s*=?\s*"[^"]*"',
                  f'applicationId = "{APP_ID}"' if kotlin
                  else f'applicationId "{APP_ID}"', text)

    # permission_handler needs compileSdk 37.
    text = text.replace("compileSdk = flutter.compileSdkVersion",
                        "compileSdk = 37")

    # arm64-v8a only
    if "abiFilters" not in text:
        if kotlin:
            text = text.replace(
                "defaultConfig {",
                'defaultConfig {\n        ndk { abiFilters += listOf("arm64-v8a") }',
                1)
        else:
            text = text.replace(
                "defaultConfig {",
                'defaultConfig {\n        ndk { abiFilters "arm64-v8a" }',
                1)

    # Release signing from key.properties when present.
    if "key.properties" not in text:
        if kotlin:
            signing = '''
import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
'''
            text = signing + text
            text = text.replace(
                "buildTypes {",
                '''signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }
    buildTypes {''', 1)
            text = text.replace(
                'signingConfig = signingConfigs.getByName("debug")',
                'signingConfig = if (keystorePropertiesFile.exists()) '
                'signingConfigs.getByName("release") '
                'else signingConfigs.getByName("debug")')
        else:
            signing = '''
def keystoreProperties = new Properties()
def keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(new FileInputStream(keystorePropertiesFile))
}
'''
            text = signing + text
            text = text.replace(
                "buildTypes {",
                '''signingConfigs {
        release {
            keyAlias keystoreProperties['keyAlias']
            keyPassword keystoreProperties['keyPassword']
            storeFile keystoreProperties['storeFile'] ? file(keystoreProperties['storeFile']) : null
            storePassword keystoreProperties['storePassword']
        }
    }
    buildTypes {''', 1)
            text = text.replace(
                "signingConfig signingConfigs.debug",
                "signingConfig keystorePropertiesFile.exists() ? "
                "signingConfigs.release : signingConfigs.debug")
    gradle.write_text(text, encoding="utf-8")

    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    m = manifest.read_text(encoding="utf-8")
    for perm in (
        "android.permission.INTERNET",
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "android.permission.READ_MEDIA_VIDEO",
        "android.permission.READ_MEDIA_AUDIO",
        "android.permission.READ_MEDIA_VISUAL_USER_SELECTED",
        # Background playback: notification controls + foreground
        # service (mediaPlayback type is mandatory on Android 14+).
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.FOREGROUND_SERVICE",
        "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
        "android.permission.WAKE_LOCK",
    ):
        if perm not in m:
            m = m.replace(
                "<application",
                f'<uses-permission android:name="{perm}" />\n    <application',
                1)
    # Legacy storage only up to Android 12L; 13+ uses READ_MEDIA_*.
    if "READ_EXTERNAL_STORAGE" not in m:
        m = m.replace(
            "<application",
            '<uses-permission android:name='
            '"android.permission.READ_EXTERNAL_STORAGE" '
            'android:maxSdkVersion="32" />\n    <application',
            1)
    m = m.replace('android:label="wei_modern_player"', 'android:label="WMP"')
    # Exclude secure-storage ciphertext from backup/transfer: it
    # is Keystore-bound and cannot decrypt on another device.
    if "fullBackupContent" not in m:
        m = m.replace(
            'android:icon="@mipmap/ic_launcher">',
            'android:icon="@mipmap/ic_launcher"\n'
            '        android:fullBackupContent="@xml/backup_rules"\n'
            '        android:dataExtractionRules="@xml/data_extraction_rules">',
            1)
    # Picture-in-picture support on the main activity.
    if "supportsPictureInPicture" not in m:
        m = m.replace(
            'android:exported="true"',
            'android:exported="true"\n            '
            'android:supportsPictureInPicture="true"',
            1)
    # singleTop: a second VIEW/SEND intent reaches onNewIntent of the
    # running activity instead of stacking a second player.
    if "android:launchMode" not in m:
        m = m.replace(
            'android:exported="true"',
            'android:exported="true"\n            '
            'android:launchMode="singleTop"',
            1)
    else:
        m = re.sub(r'android:launchMode="[^"]*"',
                   'android:launchMode="singleTop"', m, count=1)
    # Default task affinity: with the template's taskAffinity=""
    # a VIEW intent from another app could stack a second activity
    # instead of reaching onNewIntent of the running one.
    m = m.replace('android:taskAffinity=""', "")
    # Player-only activity: external VIEW/SEND opens land here, in
    # their own task, so back/close returns to the source app and a
    # background library session is preserved untouched. The icon
    # (MAIN/LAUNCHER on MainActivity) is the only library entry.
    if "PlayerActivity" not in m:
        player_activity = (
            '        <activity\n'
            '            android:name=".PlayerActivity"\n'
            '            android:exported="true"\n'
            '            android:launchMode="singleTop"\n'
            '            android:taskAffinity="com.wei.modernplayer.player"\n'
            '            android:excludeFromRecents="true"\n'
            '            android:autoRemoveFromRecents="true"\n'
            '            android:supportsPictureInPicture="true"\n'
            '            android:theme="@style/LaunchTheme"\n'
            '            android:configChanges="orientation|keyboardHidden|'
            'keyboard|screenSize|smallestScreenSize|locale|layoutDirection|'
            'fontScale|screenLayout|density|uiMode"\n'
            '            android:hardwareAccelerated="true"\n'
            '            android:windowSoftInputMode="adjustResize">'
            + _intent_filters() +
            '</activity>\n    '
        )
        m = m.replace("</application>",
                      player_activity + "</application>", 1)
    # Foreground playback service.
    if "PlaybackService" not in m:
        service = (
            '        <service\n'
            '            android:name=".PlaybackService"\n'
            '            android:exported="false"\n'
            '            android:foregroundServiceType="mediaPlayback" />\n    '
        )
        m = m.replace("</application>", service + "</application>", 1)
    manifest.write_text(m, encoding="utf-8")

    # Custom MainActivity (intent handling, content:// resolution,
    # media session). The generated file is a 5-line stub; replace it
    # wholesale, keeping its package declaration.
    kotlin_files = list(
        (ROOT / "android/app/src/main/kotlin").rglob("MainActivity.kt"))
    assert kotlin_files, "MainActivity.kt not found to patch"
    main_activity = kotlin_files[0]
    package_match = re.search(r"^package\s+([\w.]+)",
                              main_activity.read_text(encoding="utf-8"), re.M)
    assert package_match, "MainActivity package not found"
    main_activity.write_text(
        MAIN_ACTIVITY_KOTLIN.replace("__PACKAGE__", package_match.group(1))
        .lstrip("\n"), encoding="utf-8")
    print("android patched")


def patch_windows() -> None:
    if not (ROOT / "windows").exists():
        print("windows folder absent, skipped")
        return
    rc = ROOT / "windows/runner/Runner.rc"
    if rc.exists():
        text = rc.read_text(encoding="utf-8", errors="ignore")
        text = text.replace("wei_modern_player", "WMP")
        rc.write_text(text, encoding="utf-8")
    # Prefer the discrete GPU on hybrid systems: NVIDIA Optimus and AMD
    # PowerXpress drivers check these exported symbols at process start.
    # Without them Windows/ANGLE defaults to the integrated GPU and the
    # whole video pipeline saturates its 3D engine.
    main_cpp = ROOT / "windows/runner/main.cpp"
    if main_cpp.exists():
        text = main_cpp.read_text(encoding="utf-8")
        if "NvOptimusEnablement" not in text:
            exports = (
                "\n// Prefer discrete GPU (NVIDIA Optimus / AMD PowerXpress).\n"
                'extern "C" {\n'
                "  __declspec(dllexport) unsigned long NvOptimusEnablement = 1;\n"
                "  __declspec(dllexport) int "
                "AmdPowerXpressRequestHighPerformance = 1;\n"
                "}\n"
            )
            # Insert after the include block so DWORD-free types are safe.
            lines = text.splitlines(keepends=True)
            idx = 0
            for i, line in enumerate(lines):
                if line.startswith("#include"):
                    idx = i + 1
            lines.insert(idx, exports)
            main_cpp.write_text("".join(lines), encoding="utf-8")
    # Foreground activation: opened from Explorer, the player must
    # come to the front instead of sitting behind Explorer. Plain
    # SetForegroundWindow is refused by the foreground lock when
    # another app is foreground (single-instance handoff), so use
    # the AttachThreadInput dance; the forwarding process also
    # calls AllowSetForegroundWindow(running pid) from Dart.
    # Not always-on-top: normal z-order once shown.
    fw_h = ROOT / "windows/runner/flutter_window.h"
    fw_cpp = ROOT / "windows/runner/flutter_window.cpp"
    if fw_h.exists() and fw_cpp.exists():
        h = fw_h.read_text(encoding="utf-8")
        if "window_channel_" not in h:
            h = h.replace(
                "#include <flutter/flutter_view_controller.h>",
                "#include <flutter/flutter_view_controller.h>\n"
                "#include <flutter/method_channel.h>")
            h = h.replace(
                "  std::unique_ptr<flutter::FlutterViewController> "
                "flutter_controller_;",
                "  std::unique_ptr<flutter::FlutterViewController> "
                "flutter_controller_;\n"
                "  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;")
            fw_h.write_text(h, encoding="utf-8")
        cpp = fw_cpp.read_text(encoding="utf-8")
        if "BringWindowToFront" not in cpp:
            cpp = cpp.replace(
                '#include <optional>',
                '#include <optional>\n\n'
                '#include <flutter/standard_method_codec.h>\n'
                '#include <windows.h>\n'
                '#include <dxgi.h>\n'
                '#include <shlobj.h>\n'
                '#pragma comment(lib, "dxgi.lib")\n\n'
                'namespace {\n'
                '// Bring |hwnd| to the foreground even when another app\n'
                '// (Explorer) currently holds it. Attaching to the\n'
                '// foreground thread input queue lifts the foreground\n'
                '// lock for SetForegroundWindow.\n'
                'void BringWindowToFront(HWND hwnd, HWND focus_hwnd = nullptr) {\n'
                '  if (!hwnd) return;\n'
                '  if (::IsIconic(hwnd)) {\n'
                '    ::ShowWindow(hwnd, SW_RESTORE);\n'
                '  } else {\n'
                '    ::ShowWindow(hwnd, SW_SHOW);\n'
                '  }\n'
                '  HWND foreground = ::GetForegroundWindow();\n'
                '  DWORD foreground_thread =\n'
                '      foreground ? ::GetWindowThreadProcessId(foreground, '
                'nullptr) : 0;\n'
                '  DWORD current_thread = ::GetCurrentThreadId();\n'
                '  bool attached = false;\n'
                '  if (foreground_thread != 0 &&\n'
                '      foreground_thread != current_thread) {\n'
                '    attached = ::AttachThreadInput(current_thread,\n'
                '                                   foreground_thread, TRUE) != '
                'FALSE;\n'
                '  }\n'
                '  ::BringWindowToTop(hwnd);\n'
                '  ::SetForegroundWindow(hwnd);\n'
                '  ::SetActiveWindow(hwnd);\n'
                '  ::SetFocus(focus_hwnd ? focus_hwnd : hwnd);\n'
                '  if (attached) {\n'
                '    ::AttachThreadInput(current_thread, foreground_thread, '
                'FALSE);\n'
                '  }\n'
                '}\n'
                '// DXGI adapter descriptions for diagnostics: which GPUs\n'
                '// exist, in enumeration order. The discrete-GPU exports\n'
                '// request the high-performance adapter; the adapter mpv\n'
                '// actually rendered on is not exposed, so diagnostics\n'
                '// list these instead of faking a selection.\n'
                'flutter::EncodableList GpuAdapters() {\n'
                '  flutter::EncodableList out;\n'
                '  IDXGIFactory1* factory = nullptr;\n'
                '  if (FAILED(::CreateDXGIFactory1(__uuidof(IDXGIFactory1),\n'
                '                                  (void**)&factory))) {\n'
                '    return out;\n'
                '  }\n'
                '  for (UINT i = 0;; i++) {\n'
                '    IDXGIAdapter1* adapter = nullptr;\n'
                '    if (factory->EnumAdapters1(i, &adapter) == DXGI_ERROR_NOT_FOUND) break;\n'
                '    if (!adapter) break;\n'
                '    DXGI_ADAPTER_DESC1 desc{};\n'
                '    if (SUCCEEDED(adapter->GetDesc1(&desc))) {\n'
                '      char name[256] = {};\n'
                '      ::WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1,\n'
                '                            name, sizeof(name), nullptr, nullptr);\n'
                '      char buf[320] = {};\n'
                '      ::sprintf_s(buf, "%s (%llu MB)", name,\n'
                '                  (unsigned long long)(desc.DedicatedVideoMemory / 1048576));\n'
                '      out.push_back(flutter::EncodableValue(std::string(buf)));\n'
                '    }\n'
                '    adapter->Release();\n'
                '  }\n'
                '  factory->Release();\n'
                '  return out;\n'
                '}\n'
                '}  // namespace')
            cpp = cpp.replace(
                "  RegisterPlugins(flutter_controller_->engine());",
                "  RegisterPlugins(flutter_controller_->engine());\n"
                "  window_channel_ =\n"
                "      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(\n"
                "          flutter_controller_->engine()->messenger(), "
                "\"wmp/window\",\n"
                "          &flutter::StandardMethodCodec::GetInstance());\n"
                "  window_channel_->SetMethodCallHandler(\n"
                "      [this](const flutter::MethodCall<flutter::EncodableValue>& call,\n"
                "             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> "
                "result) {\n"
                "        if (call.method_name() == \"bringToFront\") {\n"
                "          BringWindowToFront(GetHandle(), GetChildContent());\n"
                "          result->Success();\n"
                "        } else if (call.method_name() == \"notifyAssocChanged\") {\n"
                "          ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST,\n"
                "                           nullptr, nullptr);\n"
                "          result->Success();\n"
                "        } else if (call.method_name() == \"gpuAdapters\") {\n"
                "          result->Success(flutter::EncodableValue(GpuAdapters()));\n"
                "        } else {\n"
                "          result->NotImplemented();\n"
                "        }\n"
                "      });")
            cpp = cpp.replace(
                "  flutter_controller_->engine()->SetNextFrameCallback([&]() {\n"
                "    this->Show();\n"
                "  });",
                "  flutter_controller_->engine()->SetNextFrameCallback([&]() {\n"
                "    this->Show();\n"
                "    // Launched by Explorer (file association): come to the\n"
                "    // front instead of opening behind Explorer.\n"
                "    BringWindowToFront(GetHandle(), GetChildContent());\n"
                "  });")
            fw_cpp.write_text(cpp, encoding="utf-8")
    print("windows patched")


def verify() -> None:
    """Fail loudly instead of silently shipping a wrong package."""
    gradle = ROOT / "android/app/build.gradle.kts"
    if gradle.exists():
        text = gradle.read_text(encoding="utf-8")
        assert f'applicationId = "{APP_ID}"' in text, "applicationId patch failed"
        assert "arm64-v8a" in text, "abiFilters patch failed"
        assert "key.properties" in text, "signing patch failed"
    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    if manifest.exists():
        m = manifest.read_text(encoding="utf-8")
        for token in (
            "READ_MEDIA_VIDEO", "READ_MEDIA_AUDIO",
            "REQUEST_INSTALL_PACKAGES", "supportsPictureInPicture",
            "android.intent.action.VIEW", "android.intent.action.SEND",
            "android.intent.action.SEND_MULTIPLE",
            'android:mimeType="video/*"', 'android:mimeType="audio/*"',
            'android:scheme="content"', 'android:scheme="file"',
            'android:scheme="http"', 'android:scheme="https"',
            'android:launchMode="singleTop"',
            "PlaybackService", "mediaPlayback",
            "PlayerActivity", "excludeFromRecents",
            "com.wei.modernplayer.player",
            "FOREGROUND_SERVICE_MEDIA_PLAYBACK", "POST_NOTIFICATIONS",
            "fullBackupContent", "dataExtractionRules",
        ):
            assert token in m, f"manifest patch failed: {token}"
        # MainActivity + PlayerActivity each carry one.
        assert m.count("android:configChanges") <= 2, "duplicate configChanges"
        assert m.count("android.intent.action.SEND\"") == 3, \
            "SEND filters duplicated (patch not idempotent)"
        kotlin_files = list(
            (ROOT / "android/app/src/main/kotlin").rglob("MainActivity.kt"))
        assert kotlin_files, "MainActivity.kt missing after patch"
        kt = kotlin_files[0].read_text(encoding="utf-8")
        for token in ("wmp/open", "onNewIntent", "prepareContent",
                      "fd://", "MediaSession", "PlaybackService",
                      "PlayerActivity", "finishAndRemoveTask",
                      "getSystemVolume", "setSystemVolume", "STREAM_MUSIC",
                      "externalStorageRoot", "nudgeOrientation",
                      "ACCELEROMETER_ROTATION",
                      "releaseOrientation",
                      "open class MainActivity", "mediaSessionStatus",
                      "foregroundService"):
            assert token in kt, f"MainActivity patch failed: {token}"
    main_cpp = ROOT / "windows/runner/main.cpp"
    if main_cpp.exists():
        text = main_cpp.read_text(encoding="utf-8")
        assert "NvOptimusEnablement" in text, "GPU export patch failed"
        assert "AmdPowerXpressRequestHighPerformance" in text
    fw_cpp = ROOT / "windows/runner/flutter_window.cpp"
    if fw_cpp.exists():
        text = fw_cpp.read_text(encoding="utf-8")
        for token in ("BringWindowToFront", "AttachThreadInput",
                      "SetForegroundWindow", "BringWindowToTop",
                      "wmp/window", "bringToFront", "gpuAdapters",
                      "notifyAssocChanged", "SHCNE_ASSOCCHANGED", "GetChildContent",
                      "WM_KEYDOWN",
                     "EnumAdapters1"):
            assert token in text, f"foreground patch failed: {token}"


if __name__ == "__main__":
    patch_android()
    patch_windows()
    verify()
    print("patch verified")
    sys.exit(0)
