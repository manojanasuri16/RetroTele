#!/bin/sh
# native/call7 build.
#   sh build.sh test     PC: ASan/UBSan build of c7_dtls + tests, run against openssl s_server
#   sh build.sh symbian  cross-compile c7_dtls.c for S60 3rd FP2 (N79) and FP1 (N82) into
#                        build/<fp2|fp1>/call7.lib (static, link with bearssl.lib from ../../../retrotls)
#   sh build.sh          both
# BearSSL: ../../../retrotls (third_party/bearssl v0.6). PC tests link its build/pc/libbearssl.a
# (made by `sh retrotls/build.sh pc`); Symbian uses the same flags as retrotls/build.sh.
set -e
cd "$(dirname "$0")"
NOKIA=$(cd ../../.. && pwd)
RTLS=${RTLS:-$NOKIA/retrotls}
SDK=${SDK:-$NOKIA/symbian-sdk}
TC=${TC:-$NOKIA/symbian-s60v3-toolchain}
BINC=$RTLS/third_party/bearssl/inc
SRC="c7_dtls.c c7_srtp.c c7_json.c c7_session.c"
C277=../call277
C277SRC="$C277/c277_crypto.c $C277/c277_msg.c $C277/c277_refl.c $C277/c277_stun.c $C277/c277_ice.c $C277/c277_rtp.c"

build_pc() {
  [ -f "$RTLS/build/pc/libbearssl.a" ] || (cd "$RTLS" && sh build.sh pc)
  mkdir -p build/pc
  CF="-std=gnu89 -Wall -Wextra -Wdeclaration-after-statement -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined -I$BINC"
  # strict C89-ish check of the library itself
  for f in $SRC; do
    gcc -std=gnu89 -pedantic -Wno-long-long -Wall -Wextra -Wdeclaration-after-statement -O2 -I"$BINC" -I$C277 \
      -c $f -o build/pc/$(basename $f .c).o
  done
  gcc $CF -std=gnu99 -o build/pc/dtls_peer tests/dtls_peer.c c7_dtls.c "$RTLS/build/pc/libbearssl.a"
  gcc $CF -o build/pc/fuzz_dtls tests/fuzz_dtls.c c7_dtls.c "$RTLS/build/pc/libbearssl.a"
  # SRTP vs RFC 3711 vectors + libsrtp2; session end to end vs OpenSSL DTLS server + libsrtp2
  gcc $CF -std=gnu99 -o build/pc/test_srtp tests/test_srtp.c "$RTLS/build/pc/libbearssl.a" -lsrtp2
  gcc $CF -std=gnu99 -Wno-unused-parameter -I$C277 -o build/pc/test_session tests/test_session.c $SRC $C277SRC \
    "$RTLS/build/pc/libbearssl.a" -lsrtp2 -lssl -lcrypto
  gcc -O1 -g -Wall -o build/pc/dtls_server tests/dtls_server.c -lssl -lcrypto
}

run_tests() {
  python3 -I tests/run_tests.py build/pc
  ./build/pc/test_srtp
  ./build/pc/test_session
  python3 -I tests/check_json.py build/pc/v7_json.txt
}

build_symbian() {
  for t in "fp2|$SDK/s60_32/|$SDK/csl-gcc/bin" "fp1|$TC/s60_31/|$TC/csl-gcc/bin"; do
    label=${t%%|*}; rest=${t#*|}; root=${rest%%|*}; bin=${rest#*|}
    (
      export EPOCROOT=$root
      export PATH=$bin:$PATH
      gccinc=$(dirname "$(arm-none-symbianelf-gcc -print-libgcc-file-name)")/include
      obj=build/$label
      rm -rf "$obj"; mkdir -p "$obj"
      for f in $SRC; do
        arm-none-symbianelf-gcc -std=gnu99 -O2 -fno-unit-at-a-time -march=armv5t -mapcs -msoft-float \
          -fexceptions -pipe -Wall -nostdinc -I"$RTLS/libc/symbian" -I"$RTLS/libc" -I"$gccinc" -I"$BINC" \
          -I$C277 -DNDEBUG -D__SYMBIAN32__ -D__GCCE__ -D__EPOC32__ -D__MARM__ -D__EABI__ -D__MARM_ARMV5__ \
          -c "$f" -o "$obj/$(basename "$f" .c).o"
      done
      arm-none-symbianelf-ar rcs "$obj/call7.lib" "$obj"/*.o
      # where STATICLIBRARY call7.lib (tgcallaudio.mmp) finds it
      mkdir -p "${EPOCROOT}epoc32/release/armv5/urel"
      cp "$obj/call7.lib" "${EPOCROOT}epoc32/release/armv5/urel/call7.lib"
      # no writable static data (pyd/DLL rule): .data and .bss must be empty
      arm-none-symbianelf-size "$obj"/*.o | tail -n +2 | while read -r text data bss rest; do
        [ "$data" = 0 ] && [ "$bss" = 0 ] || { echo "$label: writable static data: $data/$bss"; exit 1; }
      done
      echo "$label: $(wc -c <"$obj/call7.lib") bytes $obj/call7.lib ($(arm-none-symbianelf-size "$obj"/c7_dtls.o | tail -1 | awk '{print $1}') bytes code+const)"
    ) || { echo "$label: compile failed"; exit 1; }
  done
}

case ${1:-all} in
  pc) build_pc ;;
  test) build_pc; run_tests ;;
  symbian) build_symbian ;;
  all) build_pc; run_tests; build_symbian ;;
  *) echo "usage: build.sh [all|pc|test|symbian]"; exit 2 ;;
esac
