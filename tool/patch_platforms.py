#!/usr/bin/env python3
"""Patch the flutter-create generated platform folders for WMP.

Run by CI after `flutter create --platforms=android,windows .`:
- Android: applicationId, arm64-v8a only, release signing from
  android/key.properties (written by CI from secrets), install/media
  permissions for in-app updates and library scanning.
- Windows: product name.

Signing rule (overlay updates): stable AND preview builds are signed with
the same formal keystore. Only local `flutter run` debug builds use the
debug key, and those cannot overlay a formally signed build.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_ID = "com.wei.modernplayer"


def patch_android() -> None:
    if not (ROOT / "android").exists():
        print("android folder absent, skipped")
        return
    gradle = ROOT / "android/app/build.gradle.kts"
    if not gradle.exists():
        gradle = ROOT / "android/app/build.gradle"
    text = gradle.read_text()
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
    gradle.write_text(text)

    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    m = manifest.read_text()
    for perm in (
        "android.permission.INTERNET",
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "android.permission.READ_MEDIA_VIDEO",
        "android.permission.READ_MEDIA_VISUAL_USER_SELECTED",
    ):
        if perm not in m:
            m = m.replace(
                "<application",
                f'<uses-permission android:name="{perm}" />\n    <application',
                1)
    # Legacy storage only up to Android 12L; 13+ uses READ_MEDIA_VIDEO.
    if "READ_EXTERNAL_STORAGE" not in m:
        m = m.replace(
            "<application",
            '<uses-permission android:name='
            '"android.permission.READ_EXTERNAL_STORAGE" '
            'android:maxSdkVersion="32" />\n    <application',
            1)
    m = m.replace('android:label="wei_modern_player"', 'android:label="WMP"')
    # Picture-in-picture support on the main activity.
    if "supportsPictureInPicture" not in m:
        m = m.replace(
            'android:exported="true"',
            'android:exported="true"\n            '
            'android:supportsPictureInPicture="true"',
            1)
    manifest.write_text(m)
    print("android patched")


def patch_windows() -> None:
    if not (ROOT / "windows").exists():
        print("windows folder absent, skipped")
        return
    rc = ROOT / "windows/runner/Runner.rc"
    if rc.exists():
        text = rc.read_text(errors="ignore")
        text = text.replace("wei_modern_player", "WMP")
        rc.write_text(text)
    # Prefer the discrete GPU on hybrid systems: NVIDIA Optimus and AMD
    # PowerXpress drivers check these exported symbols at process start.
    # Without them Windows/ANGLE defaults to the integrated GPU and the
    # whole video pipeline saturates its 3D engine.
    main_cpp = ROOT / "windows/runner/main.cpp"
    if main_cpp.exists():
        text = main_cpp.read_text()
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
            main_cpp.write_text("".join(lines))
    print("windows patched")


def verify() -> None:
    """Fail loudly instead of silently shipping a wrong package."""
    gradle = ROOT / "android/app/build.gradle.kts"
    if gradle.exists():
        text = gradle.read_text()
        assert f'applicationId = "{APP_ID}"' in text, "applicationId patch failed"
        assert "arm64-v8a" in text, "abiFilters patch failed"
        assert "key.properties" in text, "signing patch failed"
    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    if manifest.exists():
        m = manifest.read_text()
        for perm in ("READ_MEDIA_VIDEO", "REQUEST_INSTALL_PACKAGES",
                     "supportsPictureInPicture"):
            assert perm in m, f"manifest patch failed: {perm}"
        assert m.count("android:configChanges") <= 1, "duplicate configChanges"
    main_cpp = ROOT / "windows/runner/main.cpp"
    if main_cpp.exists():
        text = main_cpp.read_text()
        assert "NvOptimusEnablement" in text, "GPU export patch failed"
        assert "AmdPowerXpressRequestHighPerformance" in text


if __name__ == "__main__":
    patch_android()
    patch_windows()
    verify()
    print("patch verified")
    sys.exit(0)
