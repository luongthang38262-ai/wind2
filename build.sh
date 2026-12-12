#!/usr/bin/env bash
# WSL2 / Linux 上一键出包：bash build.sh
#   首次会自动装依赖 + 拉 theos + 拉 iOS SDK，之后只编译。
#   墙内拉不动 github 时加镜像前缀：
#     GH=https://ghproxy.net/https://github.com bash build.sh
set -euo pipefail

export THEOS="${THEOS:-$HOME/theos}"
GH="${GH:-https://github.com}"

need_sudo() {
  if [ "$(id -u)" = "0" ]; then echo ""; else echo "sudo"; fi
}
SUDO="$(need_sudo)"

if [ ! -d "$THEOS" ]; then
  echo "==> 安装编译依赖"
  $SUDO apt update
  $SUDO apt install -y git make clang perl libssl-dev libplist-dev libpng-dev \
      libjpeg-dev libtiff-dev libwebp-dev liblcms2-dev libzstd-dev liblzma-dev \
      libcurl4-openssl-dev zlib1g-dev fakeroot xz-utils unzip ca-certificates

  echo "==> 拉 theos"
  git clone --recursive "$GH/theos/theos.git" "$THEOS"

  echo "==> 拉 iOS SDK"
  mkdir -p "$THEOS/sdks"
  curl -L "$GH/theos/sdks/archive/master.tar.gz" | tar xz -C /tmp
  mv /tmp/sdks-master/* "$THEOS/sdks/"
else
  echo "==> 复用已有 theos: $THEOS"
fi

cd "$(dirname "$0")"
echo "==> THEOS=$THEOS"
make clean
make package FINALPACKAGE=1

echo
echo "==> 产物："
ls -lh packages/*.deb
