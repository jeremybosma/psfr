#!/bin/bash
# Fetches chiaki-ng at a pinned revision and builds libchiaki (static, library only).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHIAKI_TAG="v1.10.1"
CHIAKI_SHA="f30da0aaeb96fc0026cc03683153f682352e7d7c"
V="$ROOT/vendor"
mkdir -p "$V"
if [ ! -d "$V/chiaki-ng/.git" ]; then
  git clone --depth 1 --branch "$CHIAKI_TAG" https://github.com/chiaki-ng/chiaki-ng.git "$V/chiaki-ng"
fi
cd "$V/chiaki-ng"
[ "$(git rev-parse HEAD)" = "$CHIAKI_SHA" ] || { echo "chiaki-ng is not at pinned $CHIAKI_SHA" >&2; exit 1; }
# Local changes to chiaki-ng, kept as patches so the pinned revision stays verifiable.
for p in "$ROOT"/patches/*.patch; do
  git apply --reverse --check "$p" 2>/dev/null || git apply "$p"
done
git submodule update --init --depth 1 third-party/nanopb third-party/jerasure third-party/gf-complete
if [ ! -x "$V/pyenv/bin/python3" ]; then
  python3 -m venv "$V/pyenv"
  "$V/pyenv/bin/pip" -q install protobuf==6.33.6 grpcio-tools==1.80.1
fi
cat > "$V/pyenv/bin/protoc" <<'P'
#!/bin/bash
exec "$(dirname "$0")/python3" -m grpc_tools.protoc "$@"
P
chmod +x "$V/pyenv/bin/protoc"
BREW="$(brew --prefix)"
export PKG_CONFIG_PATH="$BREW/opt/curl/lib/pkgconfig:$BREW/opt/openssl@4/lib/pkgconfig:$BREW/lib/pkgconfig"
cmake -S "$V/chiaki-ng" -B "$V/build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_PREFIX_PATH="$BREW/opt/curl;$BREW/opt/openssl@4;$BREW" \
  -DPROTOC="$V/pyenv/bin/protoc" -DPYTHON_EXECUTABLE="$V/pyenv/bin/python3" -DPython3_EXECUTABLE="$V/pyenv/bin/python3" \
  -DCHIAKI_ENABLE_GUI=OFF -DCHIAKI_ENABLE_CLI=OFF -DCHIAKI_ENABLE_TESTS=OFF \
  -DCHIAKI_ENABLE_SETSU=OFF -DCHIAKI_ENABLE_STEAMDECK_NATIVE=OFF -DCHIAKI_ENABLE_STEAM_SHORTCUT=OFF \
  -DCHIAKI_ENABLE_FFMPEG_DECODER=OFF -DCHIAKI_ENABLE_PI_DECODER=OFF -DCHIAKI_ENABLE_SPEEX=OFF \
  -DCHIAKI_USE_SYSTEM_CURL=ON -DCHIAKI_USE_SYSTEM_NANOPB=OFF -DCHIAKI_USE_SYSTEM_JERASURE=OFF \
  -DBUILD_SHARED_LIBS=OFF
cmake --build "$V/build" --target chiaki-lib
find "$V/build" -name "*.a"
