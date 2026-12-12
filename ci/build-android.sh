#!/usr/bin/env bash
# Bettbox Pro：Android arm64-v8a APK 建置腳本
# 由 .github/workflows/android-pro.yaml 呼叫（runner: ubuntu-24.04）。
set -euo pipefail

ARCH="${1:-${INPUT_ARCH:-}}"
ARCH="${ARCH:-arm64}"
echo "==> ABI: ${ARCH}"

export GRADLE_OPTS="-Dorg.gradle.vfs.watch=false"
export SENTRY_BACKEND=none
export SENTRY_DSN=""

# --- Android NDK -------------------------------------------------------------
NDK_VERSION="28.2.13676358"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"
if [ -x "${SDK_ROOT}/cmdline-tools/latest/bin/sdkmanager" ]; then
  yes | "${SDK_ROOT}/cmdline-tools/latest/bin/sdkmanager" --install "ndk;${NDK_VERSION}" >/dev/null 2>&1 || true
  echo "ANDROID_NDK=${SDK_ROOT}/ndk/${NDK_VERSION}" >> "${GITHUB_ENV:-/dev/null}"
fi
export ANDROID_NDK="${SDK_ROOT}/ndk/${NDK_VERSION}"

# --- Flutter -----------------------------------------------------------------
if ! command -v flutter >/dev/null 2>&1; then
  echo "!! flutter 不在 PATH，請確認 workflow 有先裝 Flutter" >&2
  exit 1
fi
flutter --version

# --- Gradle / Maven -----------------------------------------------------------------
mkdir -p ~/.gradle/init.d
cat > ~/.gradle/init.d/maven-mirror.gradle <<'GRADLE_EOF'
// GitHub runner 的共用 IP 常被 Maven Central 429。
// 做法：把鏡像插到 repository 容器最前面，不改寫原始 repo、不動 Plugin Portal。
def centralMirror = 'https://maven-central.storage-download.googleapis.com/maven2/'
def aliyunCentral = 'https://maven.aliyun.com/repository/central'
def aliyunPlugin = 'https://maven.aliyun.com/repository/gradle-plugin'

def addFirstRepo = { RepositoryHandler repos, String name, String url ->
    try {
        if (repos.findByName(name) != null) return
        def repo = repos.maven { r ->
            r.name = name
            r.url = url
        }
        repos.remove(repo)
        repos.addFirst(repo)
    } catch (Throwable ignored) {
        try {
            if (repos.findByName(name) == null) {
                repos.maven { r ->
                    r.name = name
                    r.url = url
                }
            }
        } catch (Throwable ignored2) {}
    }
}

beforeSettings { settings ->
    addFirstRepo(settings.pluginManagement.repositories, 'centralMirror', centralMirror)
    addFirstRepo(settings.pluginManagement.repositories, 'portalMirror', aliyunPlugin)
    addFirstRepo(settings.dependencyResolutionManagement.repositories, 'centralMirror', centralMirror)
    addFirstRepo(settings.dependencyResolutionManagement.repositories, 'aliyunCentral', aliyunCentral)
}

// 外掛子專案（file_picker 等）有自己的 buildscript 依賴，也要走鏡像。
// buildscript 可以新增 repo；project.repositories 只改寫位址，
// 以免踩到 'prefer settings repositories' 模式。
beforeProject { project ->
    addFirstRepo(project.buildscript.repositories, 'centralMirror', centralMirror)
    def rewrite = { RepositoryHandler repos ->
        repos.withType(MavenArtifactRepository).configureEach { repo ->
            def host = repo.url?.host
            if (host == 'repo.maven.apache.org' || host == 'repo1.maven.org') {
                repo.url = centralMirror
            }
        }
    }
    rewrite(project.buildscript.repositories)
    rewrite(project.repositories)
}
GRADLE_EOF

# --- Signing -----------------------------------------------------------------
# repo 沒有放簽章金鑰，release 會 fallback 到 debug signingConfig（android/app/build.gradle.kts）。
# AGP 只在 debug build 自動產生 debug keystore，release 走 debug signing 時要自己先建。
if [ ! -f "${HOME}/.android/debug.keystore" ]; then
  mkdir -p "${HOME}/.android"
  keytool -genkeypair -v \
    -keystore "${HOME}/.android/debug.keystore" \
    -storepass android -keypass android \
    -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1 || echo "!! debug keystore 建立失敗"
fi

# --- Build -------------------------------------------------------------------
rm -f ~/.pub-cache/credentials.json 2>/dev/null || true
flutter pub get
echo "==> dart analyze（僅顯示，不阻斷）"
flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tail -60 || true
dart run build_runner build --delete-conflicting-outputs
for attempt in 1 2 3; do
  echo "==> build attempt ${attempt}"
  if dart setup.dart android --arch "${ARCH}" --env pre; then
    break
  fi
  if [ "${attempt}" = "3" ]; then
    echo "!! build failed after ${attempt} attempts" >&2
    exit 1
  fi
  sleep 15
done

echo "==> dist:"
ls -lh dist || true

echo "==> APK 檢查（簽章 / ABI / sha256）"
python3 - <<'PY'
import glob, hashlib, zipfile
for path in glob.glob('dist/*.apk'):
    z = zipfile.ZipFile(path)
    names = z.namelist()
    raw = open(path, 'rb').read()
    # v1 簽章在 META-INF，v2/v3 在 zip 的 APK Signing Block（不在檔案清單裡）
    v1 = [n for n in names if n.startswith('META-INF/') and (n.endswith('.RSA') or n.endswith('.SF') or n.endswith('.DSA'))]
    v2 = b'APK Sig Block 42' in raw[-1024 * 1024:]
    sigs = v1 or (['v2/v3'] if v2 else [])
    abis = sorted({n.split('/')[1] for n in names if n.startswith('lib/')})
    digest = hashlib.sha256(raw).hexdigest()
    print(f"{path}: entries={len(names)} abis={abis} signature={sigs if sigs else 'NO'} sha256={digest}")
    if not sigs:
        print("!! APK 沒有簽章，Android 會拒絕安裝", flush=True)
PY
