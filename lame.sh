#!/bin/bash
set -euo pipefail
mkdir -p build
cd build
if [[ ! -f lame.tar.gz ]]; then
  curl -fLsS --retry 3 https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz -o lame.tar.gz
fi
echo 'ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e  lame.tar.gz' | shasum -a 256 -c -
tar xzf lame.tar.gz
touch lame-3.100/configure
cd lame-3.100
export MACOSX_DEPLOYMENT_TARGET=14.2
export CFLAGS="-O2 -Wno-error=implicit-function-declaration -Wno-error=int-conversion -ffile-prefix-map=$PWD=."
./configure --build=aarch64-apple-darwin --disable-frontend --disable-static --disable-gtktest --disable-nasm --disable-dependency-tracking --prefix=/usr/local > ../configure.log
sed -i '' '/^lame_init_old$/d' include/libmp3lame.sym
make -j4 > ../make.log
