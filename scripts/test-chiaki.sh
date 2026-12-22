#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FG_SESSION_LOG
brew="$(brew --prefix)"
# LoginPasscode plays a console on 127.0.0.1:9295.
for test in DisplaySink DualSense LoginPasscode; do
  xcrun clang -ISources/CChiakiShim -ISources/CChiakiShim/include \
    -Ivendor/chiaki-ng/lib/include -Ivendor/build/lib/include \
    -Lvendor/build/lib -Lvendor/build/third-party -Lvendor/build/third-party/nanopb \
    -L"$brew/opt/openssl@4/lib" -L"$brew/opt/curl/lib" -L"$brew/lib" \
    "Tests/CChiakiShimTests/$test.c" -o "vendor/build/test-$test" \
    -lchiaki -ljerasure -lgf_complete -lprotobuf-nanopb -lopus -ljson-c \
    -lminiupnpc -levent -lcurl -lssl -lcrypto -framework CoreServices
  "vendor/build/test-$test"
done
