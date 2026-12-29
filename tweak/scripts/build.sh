#!/bin/sh
# Usage: ./scripts/build.sh [rootless|roothide]
set -eu

SCHEME="${1:-rootless}"
case "$SCHEME" in
  rootless|roothide) ;;
  *) echo "Scheme phải là rootless hoặc roothide" >&2; exit 1 ;;
esac

if [ -z "${THEOS:-}" ]; then
  echo "Chưa đặt biến THEOS. Ví dụ: export THEOS=~/theos" >&2
  exit 1
fi
if [ ! -f "$THEOS/makefiles/common.mk" ]; then
  echo "Không thấy Theos tại $THEOS" >&2
  exit 1
fi

cd "$(dirname "$0")/.."
make clean
make package THEOS_PACKAGE_SCHEME="$SCHEME" FINALPACKAGE=1
echo "Xong. Gói .deb nằm trong thư mục packages/"
ls -1 packages/
