#!/bin/sh
set -e
platform=${1:-windows-amd64}
case $platform in
windows-amd64) arch=amd64 cc=x86_64-w64-mingw32-gcc lib=x86_64-pc-windows-gnu ;;
windows-arm64) arch=arm64 cc=aarch64-w64-mingw32-clang lib=aarch64-pc-windows-gnu ;;
*)
	echo "unknown platform $platform" >&2
	exit 2 ;;
esac
cd "$(dirname "$0")/.."
res=$PWD/app/resources/$platform
mkdir -p "$res/bin" "$res/licenses"
export CGO_ENABLED=1 GOOS=windows GOARCH=$arch CC=$cc
(cd engine/windows && go build -trimpath -o "$res/bin/tomoru-engine.exe" .)
(cd engine/asr && go build -trimpath -o "$res/bin/tomoru-asr.exe" .)

mod=$(cd engine/asr && go list -m -f '{{.Dir}}' github.com/k2-fsa/sherpa-onnx-go-windows)
for l in sherpa-onnx-c-api.dll onnxruntime.dll; do
	rm -f "$res/bin/$l"
	cp "$mod/lib/$lib/$l" "$res/bin/"
	chmod 644 "$res/bin/$l"
done
scripts/package-licenses.sh "$platform"
echo "built $res/bin/tomoru-engine.exe and tomoru-asr.exe"
