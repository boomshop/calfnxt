#!/usr/bin/env bash
# Force-rebuild SPA → embed into build VST3 Resources → install .vst3 bundles.
#
# Usage:
#   ./tools/install-user-vst3.sh                     # all plugins → ~/.vst3
#   ./tools/install-user-vst3.sh mbcomp              # one plugin (fast iterate)
#   ./tools/install-user-vst3.sh mbcomp compressor   # several
#   ./tools/install-user-vst3.sh --dest /usr/lib/vst3 mbcomp
#   ./tools/install-user-vst3.sh /usr/lib/vst3       # all → custom dest (path = dest)
#   CALFNXT_VST3_DIR=/usr/lib/vst3 ./tools/install-user-vst3.sh mbcomp
#
# For packaging, prefer cmake --install (DESTDIR/prefix) instead of this script:
#   cmake --install build --prefix /usr
#
# Stamp clearing + npm must run in this outer shell (not nested cmake --build).
# Close the plugin host if install fails with "Permission denied".
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="${BUILD_DIR:-$ROOT/build}"
JOBS="${JOBS:-$(nproc)}"
UI_STAMP="$ROOT/ui/dist/.stamp"
UI_DIR="$ROOT/ui"

# plugin_id → cmake target stem / VST3 package name (must match CMake).
declare -A PLUGIN_TARGET=(
  [equalizer]=calfnxt-equalizer
  [stereo]=calfnxt-stereo
  [transients]=calfnxt-transients
  [compressor]=calfnxt-compressor
  [expander]=calfnxt-expander
  [deesser]=calfnxt-deesser
  [delay]=calfnxt-delay
  [reverb]=calfnxt-reverb
  [mbcomp]=calfnxt-mbcomp
  [limiter]=calfnxt-limiter
  [mblimiter]=calfnxt-mblimiter
  [harmonics]=calfnxt-harmonics
  [analyzer]=calfnxt-analyzer
  [filter]=calfnxt-filter
  [ringmod]=calfnxt-ringmod
  [pulsator]=calfnxt-pulsator
  [crusher]=calfnxt-crusher
  [phaser]=calfnxt-phaser
  [flanger]=calfnxt-flanger
  [chorus]=calfnxt-chorus
  [split]=calfnxt-split
  [tuner]=calfnxt-tuner
  [octaver]=calfnxt-octaver
  [bender]=calfnxt-bender
  [impulse]=calfnxt-impulse
  [tamer]=calfnxt-tamer
  [aligner]=calfnxt-aligner
  [denoiser]=calfnxt-denoiser
  [elliptic]=calfnxt-elliptic
  [phones]=calfnxt-phones
)
declare -A PLUGIN_VST3=(
  [equalizer]=calfNXTEqualizer
  [stereo]=calfNXTStereo
  [transients]=calfNXTTransients
  [compressor]=calfNXTCompressor
  [expander]=calfNXTExpander
  [deesser]=calfNXTDeesser
  [delay]=calfNXTDelay
  [reverb]=calfNXTReverb
  [mbcomp]=calfNXTMbcomp
  [limiter]=calfNXTLimiter
  [mblimiter]=calfNXTMblimiter
  [harmonics]=calfNXTHarmonics
  [analyzer]=calfNXTAnalyzer
  [filter]=calfNXTFilter
  [ringmod]=calfNXTRingmodulator
  [pulsator]=calfNXTPulsator
  [crusher]=calfNXTCrusher
  [phaser]=calfNXTPhaser
  [flanger]=calfNXTFlanger
  [chorus]=calfNXTChorus
  [split]=calfNXTSplit
  [tuner]=calfNXTTuner
  [octaver]=calfNXTOctaver
  [bender]=calfNXTBender
  [impulse]=calfNXTImpulse
  [tamer]=calfNXTTamer
  [aligner]=calfNXTAligner
  [denoiser]=calfNXTDenoiser
  [elliptic]=calfNXTElliptic
  [phones]=calfNXTPhones
)

usage() {
  sed -n '2,16p' "$0" | sed 's/^# \?//'
  echo "Known plugins: ${!PLUGIN_TARGET[*]}"
}

DEST=""
PLUGIN_IDS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --dest)
      shift
      [[ $# -ge 1 ]] || { echo "error: --dest needs a path" >&2; exit 1; }
      DEST="$1"
      shift
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      # Bare absolute/relative path with no known plugin name → install dest.
      if [[ ${#PLUGIN_IDS[@]} -eq 0 && -z "$DEST" && ( "$1" == /* || "$1" == ./* || "$1" == ../* ) ]]; then
        DEST="$1"
      elif [[ -n "${PLUGIN_TARGET[$1]+x}" ]]; then
        PLUGIN_IDS+=("$1")
      else
        echo "error: unknown plugin or path: $1" >&2
        echo "  known: ${!PLUGIN_TARGET[*]}" >&2
        exit 1
      fi
      shift
      ;;
  esac
done

if [[ -n "$DEST" ]]; then
  export CALFNXT_VST3_DIR="$DEST"
fi
SHOW_DEST="${CALFNXT_VST3_DIR:-${HOME}/.vst3}"

if [[ ! -d "$BUILD" ]]; then
  echo "error: build dir missing: $BUILD" >&2
  echo "  configure first: cmake -S \"$ROOT\" -B \"$BUILD\" -DCMAKE_BUILD_TYPE=Release" >&2
  exit 1
fi

# Resolve which plugins to build (default: all from resources list / map).
if [[ ${#PLUGIN_IDS[@]} -eq 0 ]]; then
  PLUGIN_IDS=("${!PLUGIN_TARGET[@]}")
  # Stable order matching resources list when present.
  if [[ -f "$BUILD/calfnxt-install-resources.txt" ]]; then
    ORDERED=()
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      id="${line#calfnxt-}"
      id="${id%-resources}"
      if [[ -n "${PLUGIN_TARGET[$id]+x}" ]]; then
        ORDERED+=("$id")
      fi
    done < "$BUILD/calfnxt-install-resources.txt"
    if [[ ${#ORDERED[@]} -gt 0 ]]; then
      PLUGIN_IDS=("${ORDERED[@]}")
    fi
  fi
fi

SELECTIVE=0
if [[ ${#PLUGIN_IDS[@]} -lt ${#PLUGIN_TARGET[@]} ]]; then
  SELECTIVE=1
fi

echo "==> plugins: ${PLUGIN_IDS[*]}"
echo "==> install → $SHOW_DEST"

echo "==> clear Resources stamps (selected)"
for id in "${PLUGIN_IDS[@]}"; do
  rm -f "$BUILD/${PLUGIN_TARGET[$id]}.resources.stamp"
done
if [[ "$SELECTIVE" -eq 0 ]]; then
  rm -f "$UI_STAMP"
  rm -f "$BUILD"/calfnxt-*.resources.stamp
fi

if ! command -v node >/dev/null 2>&1; then
  echo "error: node not found (needed to rebuild the UI; Node.js >= 20.19.0)" >&2
  exit 1
fi
NODE_VERSION="$(node -p 'process.versions.node')"
if [[ "$(printf '%s\n' "20.19.0" "$NODE_VERSION" | sort -V | head -n1)" != "20.19.0" ]]; then
  echo "error: Node.js >= 20.19.0 required to rebuild the UI (found ${NODE_VERSION})" >&2
  echo "  Debian 12 / Ubuntu 24.04 distro packages ship Node 18." >&2
  echo "  Install a newer Node.js, or build from the release ui-dist tarball." >&2
  exit 1
fi

if [[ ! -f "$UI_DIR/node_modules/vite/bin/vite.js" ]]; then
  if ! command -v npm >/dev/null 2>&1; then
    echo "error: npm not found (needed to install UI dependencies)" >&2
    exit 1
  fi
  echo "==> npm ci (ui)"
  (cd "$UI_DIR" && npm ci)
fi

echo "==> rebuild SPA pack(s) (-j UI sequential Vite)"
(
  cd "$UI_DIR"
  node scripts/build-plugins.mjs "${PLUGIN_IDS[@]}"
)

# Satisfy cmake calfnxt_web_ui dependency without rebuilding every pack again.
touch "$UI_STAMP"

CMAKE_TARGETS=()
VST3_NAMES=()
for id in "${PLUGIN_IDS[@]}"; do
  CMAKE_TARGETS+=("${PLUGIN_TARGET[$id]}" "${PLUGIN_TARGET[$id]}-resources")
  VST3_NAMES+=("${PLUGIN_VST3[$id]}")
done

echo "==> build + embed (-j$JOBS): ${CMAKE_TARGETS[*]}"
# calfnxt-web-host-gtk4 is optional (skipped if webkitgtk-6.0 missing).
cmake --build "$BUILD" --target "${CMAKE_TARGETS[@]}" calfnxt-web-host -j"$JOBS" \
  || exit $?
cmake --build "$BUILD" --target calfnxt-web-host-gtk4 -j"$JOBS" 2>/dev/null || true

# Refresh web-host(+gtk4) next to bundles (shared helpers; cheap if already built).
cmake --build "$BUILD" --target calfnxt-web-host-bundles -j"$JOBS"

echo "==> install → $SHOW_DEST"
mkdir -p "$SHOW_DEST"
CONFIG="${CMAKE_BUILD_TYPE:-Release}"
# SMTG multi-config layouts use build/VST3/<Config>/; single-config may omit it.
BUNDLE_ROOT=""
for cand in "$BUILD/VST3/$CONFIG" "$BUILD/VST3/Release" "$BUILD/VST3/Debug" "$BUILD/VST3"; do
  if [[ -d "$cand" ]]; then
    BUNDLE_ROOT="$cand"
    break
  fi
done
if [[ -z "$BUNDLE_ROOT" ]]; then
  echo "error: no VST3 output dir under $BUILD/VST3" >&2
  exit 1
fi

for name in "${VST3_NAMES[@]}"; do
  src="$BUNDLE_ROOT/${name}.vst3"
  if [[ ! -d "$src" ]]; then
    # Fallback: search (Ninja single-config sometimes nests differently).
    src="$(find "$BUILD" -type d -name "${name}.vst3" 2>/dev/null | head -1 || true)"
  fi
  if [[ -z "$src" || ! -d "$src" ]]; then
    echo "error: missing built bundle ${name}.vst3 under $BUILD" >&2
    exit 1
  fi
  dst="$SHOW_DEST/${name}.vst3"
  echo "  $name.vst3 → $dst"
  rm -rf "$dst"
  mkdir -p "$dst"
  cp -a "$src"/. "$dst"/
done

# Ardour compares the plugin .so mtime to its cache (~/.cache/ardour*/vst/*.v3i).
# After every rebuild the binary is newer → existing session instances look
# "missing" until the cache is refreshed. Run the host scanner here so dev
# installs do not require a manual Plugin Manager rescan.
refresh_ardour_vst3_cache() {
  local scanner=""
  local ver
  for ver in 9 8 7; do
    if [[ -x "/usr/lib/ardour${ver}/ardour-vst3-scanner" ]]; then
      scanner="/usr/lib/ardour${ver}/ardour-vst3-scanner"
      break
    fi
  done
  if [[ -z "$scanner" ]]; then
    echo "==> Ardour VST3 scanner not found — rescan in Plugin Manager if plugins show missing"
    return 0
  fi

  local libdir
  libdir="$(dirname "$scanner")"
  echo "==> refresh Ardour VST3 cache ($scanner)"
  local failed=0
  for name in "${VST3_NAMES[@]}"; do
    if ! LD_LIBRARY_PATH="${libdir}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
      "$scanner" -f -q "$SHOW_DEST/${name}.vst3"; then
      echo "warning: Ardour scan failed for ${name}.vst3" >&2
      failed=1
    fi
  done
  if [[ "$failed" -eq 0 ]]; then
    echo "==> Ardour cache updated (reload the session if Ardour was already open)"
  fi
}
refresh_ardour_vst3_cache

echo "==> done"
for name in "${VST3_NAMES[@]}"; do
  ls -la "$SHOW_DEST/${name}.vst3/Contents/Resources/assets/"*.{js,css} 2>/dev/null | head -5 || true
done
