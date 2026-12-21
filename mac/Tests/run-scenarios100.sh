#!/usr/bin/env bash
# Runs the 100-scenario ergonomic/compatibility/performance suite AND an ASan/UBSan
# memory-safety audit of kx_shim.c. Zero mutation of user home or installed IME.
set -euo pipefail
cd "$(dirname "$0")/.."
R=${KINFX_RIME_DIR:-$PWD/build/rime}
D=${KINFX_DATA_DIR:-$PWD/build/data}
SWIFTC=${SWIFTC:-swiftc}
SDK=${SDKROOT:-$(xcrun --show-sdk-path)}
B=$(mktemp -d "${TMPDIR:-/tmp}/kinfx-scenarios100.XXXXXX")
trap 'rm -rf "$B"' EXIT

# 1. Build & run Swift hosted 100-scenario suite
clang -isysroot "$SDK" -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
  -c Sources/Shim/kx_shim.c -I "$R/dist/include" -o "$B/kx_shim.o" -mmacosx-version-min=13.0
clang -isysroot "$SDK" -fobjc-arc -I Sources/Shim -I "$R/dist/include" -c Tests/SettingsReload/QAClient.m -o "$B/qaclient.o" -mmacosx-version-min=13.0

cat > "$B/bridge.h" <<'EOF'
#include "Sources/Shim/kx_shim.h"
#include "Tests/SettingsReload/QAClient.h"
EOF

"$SWIFTC" -sdk "$SDK" -target "$(uname -m)-apple-macos13.0" -O -swift-version 5 \
  -import-objc-header "$B/bridge.h" -I "$PWD" -I "$PWD/Sources/Shim" -I "$R/dist/include" \
  Sources/Engine/*.swift Sources/App/InputController.swift Sources/App/AppInfo.swift Sources/App/CandidatePanelGeometry.swift \
  Tests/Scenarios100/main.swift "$B/kx_shim.o" "$B/qaclient.o" \
  -L "$R/dist/lib" -lrime -framework InputMethodKit -framework Cocoa -framework Carbon \
  -Xlinker -rpath -Xlinker "$R/dist/lib" -o "$B/scenarios100"

"$B/scenarios100" "$D" "$B/run"

# 2. AddressSanitizer + UndefinedBehaviorSanitizer stress audit on kx_shim.c
cat > "$B/asan_shim.c" <<'EOF'
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "kx_shim.h"

int main(int argc, char **argv) {
  kx_set_version("0.1.15");
  kx_set_min_log_level(2);
  assert(kx_start(argv[1], argv[2], argv[3], 0) == 1);
  // 500 rapid session lifecycles with typing, context reads, aborts, flushes, properties
  for (int i = 0; i < 500; i++) {
    uintptr_t s = kx_session("kinfx_quick");
    assert(s != 0 && kx_alive(s));
    kx_key(s, 'h', 0);
    kx_key(s, 'e', 0);
    kx_key(s, 'l', 0);
    char *ctx = kx_context(s);
    if (ctx) free(ctx);
    char *prop = kx_property(s, "kinfx_blur");
    if (prop) free(prop);
    kx_abort(s);
    assert(kx_take_commit(s) == NULL);
    kx_key(s, 'v', 0);
    kx_key(s, 'd', 0);
    kx_key(s, '1', 0);
    char *c = kx_take_commit(s);
    assert(c && strcmp(c, "好") == 0);
    free(c);
    kx_flush(s);
    kx_destroy(s);
  }
  printf("ASAN_SHIM PASS (500 cycles, 0 UB/ASan errors)\n");
  return 0;
}
EOF
mkdir -p "$B/asan-user/log"
cp "$D/kinfx_capture.txt" "$D/kinfx_en_unsafe.txt" "$D/kinfx_en_names.txt" "$B/asan-user/"
clang -isysroot "$SDK" -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
  -Wall -Wextra -Werror -Wno-unused-parameter \
  "$B/asan_shim.c" Sources/Shim/kx_shim.c \
  -ISources/Shim -I"$R/dist/include" \
  -L"$R/dist/lib" -lrime -Wl,-rpath,"$R/dist/lib" \
  -o "$B/asan_shim" -mmacosx-version-min=13.0
ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 "$B/asan_shim" "$D" "$B/asan-user" "$B/asan-user/log"
