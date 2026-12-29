#!/usr/bin/env bash
# Tạo lại chỉ mục APT (Packages, Packages.gz, Packages.bz2, Release)
# cho nguồn Sileo XePro từ các file .deb trong thư mục debs/.
# Chạy được trên Ubuntu (GitHub Actions) và macOS.
set -euo pipefail
cd "$(dirname "$0")"

BASE_URL="https://namkhanh030205-svg.github.io/xepro-sileo"
DEPICTION_URL="$BASE_URL/depictions/xepro.json"
mkdir -p debs

# --- Sinh Packages ---
: > Packages.tmp
shopt -s nullglob
debs=(debs/*.deb)
if [ "${#debs[@]}" -gt 0 ]; then
  if command -v dpkg-scanpackages >/dev/null 2>&1; then
    dpkg-scanpackages --multiversion debs /dev/null > Packages.tmp 2>/dev/null || true
  fi
  if [ ! -s Packages.tmp ]; then
    # Cách thủ công: đọc control từ từng .deb bằng dpkg-deb
    for deb in "${debs[@]}"; do
      dpkg-deb -f "$deb" >> Packages.tmp
      echo "Filename: $deb" >> Packages.tmp
      echo "Size: $(wc -c < "$deb" | tr -d ' ')" >> Packages.tmp
      if command -v md5sum >/dev/null 2>&1; then
        echo "MD5sum: $(md5sum "$deb" | awk '{print $1}')" >> Packages.tmp
      else
        echo "MD5sum: $(md5 -q "$deb")" >> Packages.tmp
      fi
      echo "SHA1: $(shasum -a 1 "$deb" | awk '{print $1}')" >> Packages.tmp
      echo "SHA256: $(shasum -a 256 "$deb" | awk '{print $1}')" >> Packages.tmp
      echo "" >> Packages.tmp
    done
  fi
fi

# --- Chèn Depiction/SileoDepiction cho gói XePro nếu chưa có ---
awk -v dep="$DEPICTION_URL" '
  /^Package: com\.xepro\.carplay$/ { inpkg=1 }
  /^$/ { if (inpkg && !done) { print "Depiction: " dep; print "SileoDepiction: " dep; done=1 } inpkg=0 }
  { print }
  END { if (inpkg && !done) { print "Depiction: " dep; print "SileoDepiction: " dep; print "" } }
' Packages.tmp > Packages
rm -f Packages.tmp

gzip -9 -c Packages > Packages.gz
bzip2 -9 -c Packages > Packages.bz2

# --- Sinh Release với checksum của các file chỉ mục ---
hash_line() { # $1=algo-command... dùng shasum/md5sum tùy hệ
  local file="$1"
  local size
  size=$(wc -c < "$file" | tr -d ' ')
  if command -v md5sum >/dev/null 2>&1; then MD5=$(md5sum "$file" | awk '{print $1}'); else MD5=$(md5 -q "$file"); fi
  SHA1=$(shasum -a 1 "$file" | awk '{print $1}')
  SHA256=$(shasum -a 256 "$file" | awk '{print $1}')
  echo "$MD5 $size $file" >> .md5sums
  echo "$SHA1 $size $file" >> .sha1sums
  echo "$SHA256 $size $file" >> .sha256sums
}
: > .md5sums; : > .sha1sums; : > .sha256sums
for f in Packages Packages.gz Packages.bz2; do hash_line "$f"; done

{
  echo "Origin: XePro"
  echo "Label: XePro"
  echo "Suite: stable"
  echo "Codename: stable"
  echo "Architectures: iphoneos-arm64"
  echo "Components: main"
  echo "Description: Nguồn Sileo chính thức của XePro - tweak CarPlay cho iOS 15-18 (rootless)."
  echo "MD5Sum:"
  sed 's/^/ /' .md5sums
  echo "SHA1:"
  sed 's/^/ /' .sha1sums
  echo "SHA256:"
  sed 's/^/ /' .sha256sums
} > Release
rm -f .md5sums .sha1sums .sha256sums

echo "Đã tạo Packages ($(grep -c '^Package:' Packages || true) gói), Packages.gz, Packages.bz2, Release"
