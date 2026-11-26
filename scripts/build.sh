#!/usr/bin/env bash
# Builds the engine inside the build container (see Dockerfile). Safe to run again: it reuses the
# source and compiled files in /build and only redoes what changed.
#
#   BUILD_JOBS   parallel compile jobs (default: number of CPUs)
#   OUTPUT_DIR   where the release files go (default: /output)
set -euo pipefail

# shellcheck disable=SC1091
source /engine/engine.env
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
OUTPUT_DIR="${OUTPUT_DIR:-/output}"
LO_DIR=/build/lo
PATCHES=(/engine/patches/*.patch)

log() { printf '\n== %s  [%s]\n' "$1" "$(date -u +%H:%M:%S)"; }

log "Emscripten ${EMSDK_VERSION}"
# shellcheck disable=SC1091
source /opt/emsdk/emsdk_env.sh >/dev/null
emcc --version | head -1

log "LibreOffice source ${LO_TAG}"
if [ ! -d "${LO_DIR}/.git" ]; then
  git clone --depth 1 --branch "${LO_TAG}" "${LO_GIT}" "${LO_DIR}"
fi
cd "${LO_DIR}"
actual="$(git rev-parse HEAD)"
if [ "${actual}" != "${LO_COMMIT}" ]; then
  echo "Source is at ${actual}, expected ${LO_COMMIT} for ${LO_TAG}. Delete the build volume and start again." >&2
  exit 1
fi
echo "commit ${actual} (matches engine.env)"

log "Extra fonts"
# Fetched before the long build, so a moved or changed file stops the run straight away.
EXTRA=/build/extra
mkdir -p "${EXTRA}"
cjk_font="${EXTRA}/$(basename "${CJK_FONT_URL}")"
if ! echo "${CJK_FONT_SHA256}  ${cjk_font}" | sha256sum -c --status - 2>/dev/null; then
  curl -fsSL --retry 3 -o "${cjk_font}" "${CJK_FONT_URL}"
  curl -fsSL --retry 3 -o "${EXTRA}/NotoSansCJK-LICENSE.txt" "${CJK_FONT_LICENSE_URL}"
fi
echo "${CJK_FONT_SHA256}  ${cjk_font}" | sha256sum -c -

log "Patches"
# In name order (0001, 0002, ...); each is skipped if it is already in the tree.
for patch in "${PATCHES[@]}"; do
  if git apply --reverse --check "${patch}" 2>/dev/null; then
    echo "$(basename "${patch}"): already applied"
  else
    git apply "${patch}"
    echo "$(basename "${patch}"): applied"
  fi
done

log "Configure"
stamp="$(sha256sum /engine/config/autogen.input "${PATCHES[@]}" | sha256sum | cut -c1-16)"
if [ -f config_host.mk ] && [ "$(cat .yaproq-config-stamp 2>/dev/null)" = "${stamp}" ]; then
  echo "configuration unchanged"
else
  cp /engine/config/autogen.input autogen.input
  ./autogen.sh
  echo "${stamp}" > .yaproq-config-stamp
fi
grep -E '^export (MPL_SUBSET|ENABLE_WASM_STRIP|DISABLE_GUI)=' config_host.mk || true
if ! grep -q '^export MPL_SUBSET=TRUE' config_host.mk; then
  echo "MPL_SUBSET is not on: the build would include GPL/LGPL-only parts. Stopping." >&2
  exit 1
fi

log "Build (${BUILD_JOBS} jobs)"
# The user autotext pack expects files a headless build never creates; supply empty ones when the folder
# appears (same workaround as the upstream build script).
autotext_dir="${LO_DIR}/workdir/CustomTarget/extras/source/autotext/user/mytexts"
(
  while sleep 10; do
    if [ -d "${autotext_dir}" ] && [ ! -f "${autotext_dir}/BlockList.xml" ]; then
      mkdir -p "${autotext_dir}/META-INF"
      printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
        '<block-list:block-list xmlns:block-list="http://openoffice.org/2001/block-list"/>' \
        > "${autotext_dir}/BlockList.xml"
      printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
        '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">' \
        ' <manifest:file-entry manifest:media-type="application/vnd.sun.star.autotext" manifest:full-path="/"/>' \
        ' <manifest:file-entry manifest:media-type="text/xml" manifest:full-path="BlockList.xml"/>' \
        '</manifest:manifest>' > "${autotext_dir}/META-INF/manifest.xml"
      touch "${autotext_dir}/mimetype"
    fi
  done
) &
helper=$!
trap 'kill ${helper} 2>/dev/null || true' EXIT

started=$(date +%s)
make -j"${BUILD_JOBS}"
echo "build took $(( ($(date +%s) - started) / 60 )) min"
ccache -s 2>/dev/null | head -12 || true

log "Package"
rm -rf "${OUTPUT_DIR:?}"/*
mkdir -p "${OUTPUT_DIR}/licenses"
ls -l instdir/program | grep -i soffice || true
# The patch builds the loader as an ES module (soffice.mjs); older setups name it soffice.js.
loader=""
for name in soffice.mjs soffice.js; do
  if [ -f "instdir/program/${name}" ]; then loader="${name}"; break; fi
done
if [ -z "${loader}" ]; then
  echo "No soffice.mjs or soffice.js in instdir/program." >&2
  exit 1
fi
cp instdir/program/soffice.wasm "instdir/program/${loader}" instdir/program/soffice.data "${OUTPUT_DIR}/"
for extra in soffice.worker.mjs soffice.worker.js; do
  if [ -f "instdir/program/${extra}" ]; then cp "instdir/program/${extra}" "${OUTPUT_DIR}/"; fi
done
# The file packager writes the build path of soffice.data into the loader; make it relative.
sed -i -E 's#(PACKAGE_NAME *= *)(["'"'"'])[^"'"'"']*emscripten_fs_image/soffice\.data\2#\1\2soffice.data\2#g;
           s#datafile_[^"'"'"']*emscripten_fs_image/soffice\.data#datafile_soffice.data#g' "${OUTPUT_DIR}/${loader}"
if grep -q 'emscripten_fs_image' "${OUTPUT_DIR}/${loader}"; then
  echo "warning: ${loader} still mentions the build path of soffice.data:" >&2
  grep -o '.\{60\}emscripten_fs_image.\{40\}' "${OUTPUT_DIR}/${loader}" | head -3 >&2 || true
fi
for f in instdir/LICENSE* instdir/NOTICE* instdir/CREDITS*; do
  if [ -e "$f" ]; then cp "$f" "${OUTPUT_DIR}/licenses/"; fi
done
cp /engine/patches/*.patch "${OUTPUT_DIR}/licenses/"
cp "${cjk_font}" "${OUTPUT_DIR}/"
cp "${EXTRA}/NotoSansCJK-LICENSE.txt" "${OUTPUT_DIR}/licenses/"

python3 - "${OUTPUT_DIR}" "${LO_DIR}" <<'EOF'
import hashlib, json, os, subprocess, sys, datetime
out, lo = sys.argv[1], sys.argv[2]
env = dict(l.strip().split('=', 1) for l in open('/engine/engine.env') if '=' in l and not l.startswith('#'))
def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''): h.update(b)
    return h.hexdigest()
files = {}
for name in sorted(os.listdir(out)):
    p = os.path.join(out, name)
    if os.path.isfile(p): files[name] = {'bytes': os.path.getsize(p), 'sha256': sha(p)}
fonts_dir = os.path.join(lo, 'instdir/share/fonts/truetype')
fonts = sorted(f for f in os.listdir(fonts_dir) if f.lower().endswith(('.ttf', '.otf'))) if os.path.isdir(fonts_dir) else []
manifest = {
    'libreoffice': {'tag': env['LO_TAG'], 'commit': env['LO_COMMIT'], 'git': env['LO_GIT']},
    'emscripten': env['EMSDK_VERSION'],
    'baseImage': env['BASE_IMAGE'],
    'patches': {n: sha(os.path.join('/engine/patches', n)) for n in sorted(os.listdir('/engine/patches'))},
    'configure': open('/engine/config/autogen.input').read().split(),
    'fonts': fonts,
    # Shipped beside the engine; the app writes them into instdir/share/fonts/truetype before start-up.
    'extraFonts': [n for n in files if n.lower().endswith(('.ttc', '.ttf', '.otf'))],
    'files': files,
    'builtAt': datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='seconds'),
}
json.dump(manifest, open(os.path.join(out, 'manifest.json'), 'w'), indent=2)
with open(os.path.join(out, 'SHA256SUMS'), 'w') as f:
    for n, v in files.items(): f.write(f"{v['sha256']}  {n}\n")
print(json.dumps({k: v['bytes'] for k, v in files.items()}, indent=2))
print(f'{len(fonts)} fonts')
EOF

log "Done: ${OUTPUT_DIR}"
ls -lh "${OUTPUT_DIR}"
