#!/bin/bash
# LineageOS 14.1 build script for OPPO A37m (MT6750)
# Runs inside the ubuntu:18.04 container with cwd=/build

set -o pipefail

DIAG=/build/diag.txt
: > "$DIAG"

export DEBIAN_FRONTEND=noninteractive
apt-get update || exit 1
apt-get install -y --no-install-recommends \
  bc bison build-essential ccache curl flex g++-multilib gcc-multilib \
  git gnupg gperf imagemagick lib32ncurses5-dev lib32readline-dev \
  lib32z1-dev liblz4-tool libncurses5-dev libsdl1.2-dev \
  libssl-dev libxml2 libxml2-utils lzop patch pngcrush rsync schedtool \
  squashfs-tools unzip xz-utils zip zlib1g-dev openjdk-8-jdk python python3 wget || exit 1

curl -s https://storage.googleapis.com/git-repo-downloads/repo > /usr/local/bin/repo
chmod a+x /usr/local/bin/repo
sed -i '1s|.*|#!/usr/bin/env python3|' /usr/local/bin/repo

chown -R 0:0 /build
git config --global --add safe.directory '*'
git config --global --add safe.directory /build
git config --global user.email 'ci@localhost'
git config --global user.name 'CI Builder'
git config --global color.ui false
git config --global http.postBuffer 524288000

export USE_CCACHE=1
export CCACHE_DIR=/build/.ccache
ccache -M 20G

mkdir -p /build/lineage
cd /build/lineage || exit 1

repo init -u https://github.com/LineageOS/android.git -b cm-14.1 --depth=1 || exit 1
repo sync -c -f --no-tags --no-clone-bundle --force-sync -j 8 || \
  repo sync -c -f --no-tags --no-clone-bundle --force-sync -j 4 || \
  echo 'SYNC_WARN: continuing'

{
  echo '### webview prebuilt dir (arm64)'
  ls -la external/chromium-webview/prebuilt/arm64 2>&1 || true
} >> "$DIAG"

git clone --depth=1 -b cm-14.1 \
  https://github.com/Jakesoso/android_device_oppo_A37-los14.1.git device/oppo/A37 || exit 1
git clone --depth=1 \
  https://github.com/peasoft/android_vendor_oppo_A37.git vendor/oppo/A37 || exit 1

# point AndroidProducts.mk at lineage.mk (it ships pointing at device_A37.mk which has no PRODUCT_NAME)
sed -i 's/device_A37/lineage/' device/oppo/A37/AndroidProducts.mk
sh device/oppo/A37/patches/install.sh || echo 'PATCH_WARN: install.sh returned non-zero'

# ---- drop the webview module: LineageOS deleted the prebuilt APK upstream ----
# make sure the file ends with a newline, otherwise the append is swallowed
sed -i -e '$a\' device/oppo/A37/lineage.mk
printf '\n# drop webview: the prebuilt APK no longer exists upstream\nPRODUCT_PACKAGES := $(filter-out webview,$(PRODUCT_PACKAGES))\n' >> device/oppo/A37/lineage.mk

# also strip a bare "webview \" entry from the CM common config, if it is there
if [ -f vendor/cm/config/common.mk ]; then
  sed -i '/^[[:space:]]*webview[[:space:]]*\\$/d' vendor/cm/config/common.mk
fi

{
  echo '### AndroidProducts.mk'
  cat device/oppo/A37/AndroidProducts.mk
  echo '### lineage.mk last 8 lines'
  tail -8 device/oppo/A37/lineage.mk
  echo '### PRODUCT_NAME in lineage.mk'
  grep -n PRODUCT_NAME device/oppo/A37/lineage.mk || true
  echo '### webview refs in vendor/cm/config'
  grep -rn 'webview' vendor/cm/config/ 2>/dev/null | head -20 || echo 'none'
  echo '### webview refs in device tree'
  grep -rn 'webview' device/oppo/A37/ 2>/dev/null | head -20 || echo 'none'
} >> "$DIAG"

source build/envsetup.sh
lunch lineage_A37-eng || exit 1

{
  echo '### lunch result'
  echo "TARGET_PRODUCT=$TARGET_PRODUCT"
  echo "TARGET_DEVICE=$TARGET_DEVICE"
  echo '### webview count in resolved PRODUCT_PACKAGES'
  if [ -f "$OUT/previous_build_config.mk" ]; then
    echo "occurrences: $(grep -o webview "$OUT/previous_build_config.mk" | wc -l)"
  else
    echo "previous_build_config.mk not found (OUT=$OUT)"
  fi
} >> "$DIAG"

mka bacon 2>&1 | tee /build/build.log || { echo 'STUB_WEBVIEW: creating placeholder apk'; mkdir -p /tmp/wvstub; echo stub > /tmp/wvstub/stub.txt; rm -f external/chromium-webview/prebuilt/arm64/webview.apk; ( cd /tmp/wvstub && zip -q -X /build/lineage/external/chromium-webview/prebuilt/arm64/webview.apk stub.txt ); echo 'RETRY_BUILD'; mka bacon 2>&1 | tee -a /build/build.log; }
