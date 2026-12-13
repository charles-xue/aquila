#!/bin/sh
set -e
platform=${1:-linux-amd64}
case $platform in
linux-amd64) arch=amd64 lib=x86_64-unknown-linux-gnu ;;
linux-arm64) arch=arm64 lib=aarch64-unknown-linux-gnu ;;
*)
	echo "unknown platform $platform" >&2
	exit 2 ;;
esac
cd "$(dirname "$0")/.."
res=$PWD/app/resources/$platform
mkdir -p "$res/bin" "$res/licenses"
export CGO_ENABLED=1 GOOS=linux GOARCH=$arch
(cd engine/linux && go build -trimpath -o "$res/bin/tomoru-engine" .)
(cd engine/asr && go build -trimpath -o "$res/bin/tomoru-asr" .)

mod=$(cd engine/asr && go list -m -f '{{.Dir}}' github.com/k2-fsa/sherpa-onnx-go-linux)
for l in libsherpa-onnx-c-api.so libonnxruntime.so; do
	rm -f "$res/bin/$l"
	cp "$mod/lib/$lib/$l" "$res/bin/"
	chmod 755 "$res/bin/$l"
done
for bin in tomoru-engine tomoru-asr; do
	patchelf --set-rpath '$ORIGIN' "$res/bin/$bin"
done
scripts/package-licenses.sh "$platform"
echo "built $res/bin/tomoru-engine and tomoru-asr"
