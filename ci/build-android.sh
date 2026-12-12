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
cat > ~/.gradle/init.d/maven-mirror.gradle <<'EOF'
// GitHub runner 的共用 IP 常被 Maven Central 429，改用 Google / Aliyun 鏡像。
def centralMirror = 'https://maven-central.storage-download.googleapis.com/maven2/'
def aliyunCentral = 'https://maven.aliyun.com/repository/central'
def aliyunPlugin = 'https://maven.aliyun.com/repository/gradle-plugin'

def redirect = { RepositoryHandler repositories ->
    repositories.withType(MavenArtifactRepository).configureEach { repo ->
        def host = repo.url?.host
        if (host == 'repo.maven.apache.org' || host == 'repo1.maven.org') {
            repo.url = centralMirror
        } else if (host == 'plugins.gradle.org') {
            repo.url = aliyunPlugin
        }
    }
}

def addFallbacks = { RepositoryHandler repositories ->
    repositories.maven { name = 'aliyunCentralFallback'; url = aliyunCentral }
    repositories.maven { name = 'googleCentralFallback'; url = centralMirror }
}

beforeSettings { settings ->
    redirect(settings.pluginManagement.repositories)
    redirect(settings.dependencyResolutionManagement.repositories)
    addFallbacks(settings.pluginManagement.repositories)
    addFallbacks(settings.dependencyResolutionManagement.repositories)
}
beforeProject { project ->
    redirect(project.buildscript.repositories)
    redirect(project.repositories)
    addFallbacks(project.buildscript.repositories)
    addFallbacks(project.repositories)
}
EOF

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
