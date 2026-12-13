#!/bin/sh
set -e
cd "$(dirname "$0")"
case $(uname -s) in
CLANGARM64*) platform=${1:-windows-arm64} ;;
MINGW* | MSYS*) platform=${1:-windows-amd64} ;;
Linux)
	case $(uname -m) in
	aarch64 | arm64) platform=${1:-linux-arm64} ;;
	*) platform=${1:-linux-amd64} ;;
	esac ;;
*) platform=${1:-darwin-arm64} ;;
esac
case $platform in
darwin-arm64)
	./build-engine-mac.sh
	./build-asr.sh ;;
windows-amd64 | windows-arm64)
	./build-engine-windows.sh "$platform" ;;
linux-amd64 | linux-arm64)
	./build-engine-linux.sh "$platform" ;;
*)
	echo "unknown platform $platform" >&2
	exit 2 ;;
esac
./fetch-vad.sh
./fetch-llama.sh "$platform"
