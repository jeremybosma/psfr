#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FG_SESSION_LOG
brew="$(brew --prefix)"
xcrun clang -ISources/CChiakiShim -ISources/CChiakiShim/include \
  -Ivendor/chiaki-ng/lib/include -Ivendor/build/lib/include \
  -Lvendor/build/lib -Lvendor/build/third-party -Lvendor/build/third-party/nanopb \
  -L"$brew/opt/openssl@4/lib" -L"$brew/opt/curl/lib" -L"$brew/lib" \
  Tests/CChiakiShimTests/DisplaySink.c -o vendor/build/test-display-sink \
  -lchiaki -ljerasure -lgf_complete -lprotobuf-nanopb -lopus -ljson-c \
  -lminiupnpc -levent -lcurl -lssl -lcrypto -framework CoreServices
vendor/build/test-display-sink
