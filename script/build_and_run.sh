#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="MovieMode"
BUNDLE_ID="com.liewcf.MovieMode"
APP_VERSION="0.3.0"
BUILD_VERSION="3"
MIN_SYSTEM_VERSION="13.0"

usage() {
  echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--build-only|--package]" >&2
  exit 2
}

[[ $# -le 1 ]] || usage
case "$MODE" in
  --debug|debug) BUILD_CONFIGURATION=debug ;;
  run|--logs|logs|--telemetry|telemetry|--verify|verify|--build-only|--package)
    BUILD_CONFIGURATION=release ;;
  *) usage ;;
esac

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
INSTALL_LOCK="$DIST_DIR/.MovieMode-install.lock"

cd "$ROOT_DIR"
if [[ -L "$DIST_DIR" ]]; then
  echo "Refusing to write to a symlinked dist directory." >&2
  exit 1
fi
mkdir -p "$DIST_DIR"
STAGE_DIR="$(mktemp -d "$DIST_DIR/.MovieMode-build.XXXXXX")"
STAGED_BUNDLE="$STAGE_DIR/$APP_NAME.app"
STAGED_CONTENTS="$STAGED_BUNDLE/Contents"
STAGED_BINARY="$STAGED_CONTENTS/MacOS/$APP_NAME"
PREVIOUS_BUNDLE="$STAGE_DIR/previous.app"
release_lock=false
smoke_pid=

cleanup() {
  if [[ -n "$smoke_pid" ]]; then
    kill -KILL "$smoke_pid" 2>/dev/null || true
    wait "$smoke_pid" 2>/dev/null || true
  fi

  if [[ -d "$PREVIOUS_BUNDLE" && ! -e "$APP_BUNDLE" && ! -L "$APP_BUNDLE" ]] &&
      ! mv "$PREVIOUS_BUNDLE" "$APP_BUNDLE"; then
    echo "Could not restore the previous app bundle. It remains at $PREVIOUS_BUNDLE." >&2
  else
    rm -rf "$STAGE_DIR"
  fi

  if [[ "$release_lock" == true ]]; then
    rmdir "$INSTALL_LOCK"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

build_options=(--configuration "$BUILD_CONFIGURATION" --product "$APP_NAME")
if [[ "$MODE" == --package ]]; then
  build_options+=(--arch arm64 --arch x86_64)
fi
swift build "${build_options[@]}"
BUILD_BINARY="$(swift build "${build_options[@]}" --show-bin-path)/$APP_NAME"

non_system_rpaths() {
  /usr/bin/otool -arch all -l "$1" | /usr/bin/awk '
    $1 == "cmd" { is_rpath = ($2 == "LC_RPATH") }
    is_rpath && $1 == "path" {
      sub(/^[[:space:]]*path[[:space:]]+/, "")
      sub(/ \(offset [0-9]+\)$/, "")
      if (!/^\/(usr\/lib|System\/Library)(\/|$)/ &&
          !/^@(loader|executable)_path(\/|$)/ && !seen[$0]++) {
        print
      }
    }
  '
}

strip_release_slice() {
  local binary="$1"
  local rpaths rpath
  local delete_options=()

  /usr/bin/strip -S -no_code_signature_warning "$binary"
  rpaths="$(non_system_rpaths "$binary")"
  if [[ -n "$rpaths" ]]; then
    while IFS= read -r rpath; do
      delete_options+=(-delete_rpath "$rpath")
    done <<<"$rpaths"
    /usr/bin/install_name_tool "${delete_options[@]}" "$binary"
  fi
}

prepare_release_binary() {
  if [[ "$MODE" != --package ]]; then
    strip_release_slice "$STAGED_BINARY"
    return
  fi

  # SwiftPM can give each architecture different, build-only runtime search paths.
  local arm="$STAGE_DIR/MovieMode-arm64"
  local intel="$STAGE_DIR/MovieMode-x86_64"
  /usr/bin/lipo "$STAGED_BINARY" -thin arm64 -output "$arm"
  /usr/bin/lipo "$STAGED_BINARY" -thin x86_64 -output "$intel"
  strip_release_slice "$arm"
  strip_release_slice "$intel"
  /usr/bin/lipo "$arm" "$intel" -create -output "$STAGED_BINARY"
}

mkdir -p "$STAGED_CONTENTS/MacOS" "$STAGED_CONTENTS/Resources"
/bin/cp -X "$BUILD_BINARY" "$STAGED_BINARY"
/bin/cp -X "$ROOT_DIR/Assets/MovieMode.icns" "$STAGED_CONTENTS/Resources/MovieMode.icns"
/bin/cp -X "$ROOT_DIR/LICENSE" "$STAGED_CONTENTS/Resources/LICENSE"
if [[ "$BUILD_CONFIGURATION" == release ]]; then
  prepare_release_binary
fi

cat >"$STAGED_CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>MovieMode.icns</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_VERSION</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

verify_bundle() {
  local bundle="$1"
  local binary="$bundle/Contents/MacOS/$APP_NAME"
  local rpaths
  /usr/bin/plutil -lint "$bundle/Contents/Info.plist"
  /usr/bin/codesign --verify --strict --all-architectures "$bundle"
  if ! /usr/bin/cmp -s "$ROOT_DIR/LICENSE" "$bundle/Contents/Resources/LICENSE"; then
    echo "The MovieMode bundle is missing the project license." >&2
    return 1
  fi
  if [[ "$BUILD_CONFIGURATION" == release ]]; then
    rpaths="$(non_system_rpaths "$binary")"
    if [[ -n "$rpaths" ]]; then
      echo "The release binary contains unexpected runtime search paths." >&2
      return 1
    fi
  fi
  if [[ "$MODE" == --package ]]; then
    /usr/bin/lipo "$binary" -verify_arch arm64
    /usr/bin/lipo "$binary" -verify_arch x86_64
    if LC_ALL=C /usr/bin/grep -aFq -- "$ROOT_DIR" "$binary"; then
      echo "The release binary contains the local checkout path." >&2
      return 1
    fi
  fi
}

/usr/bin/codesign --force --sign - "$STAGED_BUNDLE"
verify_bundle "$STAGED_BUNDLE"

package_bundle() {
  local archive_name="$APP_NAME-v$APP_VERSION.zip"
  local archive="$DIST_DIR/$archive_name"
  local extracted="$STAGE_DIR/extracted"

  /usr/bin/ditto -c -k --keepParent --norsrc --noextattr --noqtn --noacl \
    "$STAGED_BUNDLE" "$STAGE_DIR/$archive_name"
  /usr/bin/ditto -x -k "$STAGE_DIR/$archive_name" "$extracted"
  verify_bundle "$extracted/$APP_NAME.app"
  if [[ -e "$archive" && ! -f "$archive" ]] || [[ -L "$archive" ]]; then
    echo "Refusing to overwrite $archive." >&2
    return 1
  fi
  mv -fh "$STAGE_DIR/$archive_name" "$archive"
  echo "Packaged $archive"
  /usr/bin/shasum -a 256 "$archive"
}

verify_launch() {
  local log_file="$STAGE_DIR/smoke.log"
  local elapsed status=0

  "$STAGED_BINARY" --verify-launch >"$log_file" 2>&1 &
  smoke_pid=$!
  for ((elapsed = 0; elapsed < 100; elapsed++)); do
    if ! kill -0 "$smoke_pid" 2>/dev/null; then
      wait "$smoke_pid" || status=$?
      smoke_pid=
      if [[ "$status" == 0 ]] && /usr/bin/grep -Fxq "MovieMode startup verified" "$log_file"; then
        echo "MovieMode startup verified"
        return 0
      fi
      cat "$log_file" >&2
      echo "MovieMode startup verification failed (exit $status)." >&2
      return 1
    fi
    sleep 0.1
  done

  cat "$log_file" >&2
  echo "MovieMode startup verification timed out." >&2
  return 1
}

check_running_app() {
  local pids pid process_path elapsed
  local local_pids=()
  if pids="$(/usr/bin/pgrep -U "$UID" -x "$APP_NAME")"; then
    while IFS= read -r pid; do
      if ! process_path="$(/bin/ps -ww -p "$pid" -o comm=)" || [[ -z "$process_path" ]]; then
        if kill -0 "$pid" 2>/dev/null; then
          echo "Could not identify the running MovieMode process." >&2
          return 1
        fi
        continue
      fi
      if [[ "$process_path" == "$APP_BINARY" ]]; then
        local_pids+=("$pid")
      elif [[ "$MODE" != --build-only ]]; then
        echo "Quit the other running MovieMode copy before starting this one." >&2
        return 1
      fi
    done <<<"$pids"
  elif [[ $? == 1 ]]; then
    return 0
  else
    echo "Could not determine whether MovieMode is running." >&2
    return 1
  fi

  if [[ -z "${local_pids[0]:-}" ]]; then
    return 0
  fi
  if [[ "$MODE" == --build-only ]]; then
    echo "Quit the local MovieMode copy before replacing its app bundle." >&2
    return 1
  fi

  for pid in "${local_pids[@]}"; do
    if ! kill -0 "$pid" 2>/dev/null; then
      continue
    fi
    if ! process_path="$(/bin/ps -ww -p "$pid" -o comm=)" || [[ "$process_path" != "$APP_BINARY" ]]; then
      echo "Could not confirm the local MovieMode process before stopping it." >&2
      return 1
    fi
    kill -TERM "$pid"
    for ((elapsed = 0; elapsed < 30; elapsed++)); do
      if ! kill -0 "$pid" 2>/dev/null; then
        break
      fi
      sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "MovieMode is still running at $APP_BINARY." >&2
      return 1
    fi
  done
}

install_bundle() {
  local existing_id
  if ! mkdir "$INSTALL_LOCK"; then
    echo "Could not lock the MovieMode bundle for replacement." >&2
    return 1
  fi
  release_lock=true
  if [[ -L "$APP_BUNDLE" ]] || [[ -e "$APP_BUNDLE" && ! -d "$APP_BUNDLE" ]]; then
    echo "Refusing to overwrite $APP_BUNDLE." >&2
    return 1
  fi
  if [[ -d "$APP_BUNDLE" ]] &&
      { ! existing_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - \
        "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null)" || [[ "$existing_id" != "$BUNDLE_ID" ]]; }; then
    echo "Refusing to overwrite an app with an unexpected bundle identifier at $APP_BUNDLE." >&2
    return 1
  fi
  if [[ "$MODE" != --build-only || -d "$APP_BUNDLE" ]]; then
    check_running_app
  fi
  if [[ -d "$APP_BUNDLE" ]]; then
    mv "$APP_BUNDLE" "$PREVIOUS_BUNDLE"
  fi
  mv "$STAGED_BUNDLE" "$APP_BUNDLE"
}

unlock_install() {
  rmdir "$INSTALL_LOCK"
  release_lock=false
}

case "$MODE" in
  --package)
    package_bundle
    ;;
  --verify|verify)
    verify_launch
    ;;
  *)
    install_bundle
    case "$MODE" in
      --build-only) echo "Built $APP_BUNDLE" ;;
      --debug|debug) lldb -- "$APP_BINARY" ;;
      run) /usr/bin/open "$APP_BUNDLE" ;;
      --logs|logs)
        /usr/bin/open "$APP_BUNDLE"
        unlock_install
        /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
        ;;
      --telemetry|telemetry)
        /usr/bin/open "$APP_BUNDLE"
        unlock_install
        /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
        ;;
    esac
    ;;
esac
