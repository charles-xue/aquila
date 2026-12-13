#!/bin/sh
set -e
TAG=b11960
platform=${1:-darwin-arm64}
case $platform in
darwin-arm64)
	SHA256=58e5a5e1d7c2bf66cedd9c29e0323f3e570660a70a1e2156d32eed08f4cc1e3c
	URL=https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-macos-arm64.tar.gz ;;
windows-amd64)
	mingw=x86_64-w64-mingw32
	SHA256=bac6914b5e83523eb008c6789eaa12669f93fbc196c3b9e8237b6672323b33e9
	URL=https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-win-vulkan-x64.zip ;;
windows-arm64)
	mingw=aarch64-w64-mingw32
	SHA256=cd375e330452496aadf8a872cde6d48c92e51d598088e5575a32a0d43bc0c9f0
	URL=https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-win-vulkan-arm64.zip ;;
linux-amd64)
	SHA256=164199e978304bb32a8a6c24b8efa015528ddf286821596eab676c90b375feac
	URL=https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-ubuntu-vulkan-x64.tar.gz ;;
linux-arm64)
	SHA256=22d1f852055a95a5c969b90326a2b68b4618eca6c54638bae27b4ee603031d53
	URL=https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-ubuntu-vulkan-arm64.tar.gz ;;
*)
	echo "unknown platform $platform" >&2
	exit 2 ;;
esac

cd "$(dirname "$0")/.."
res=app/resources/$platform
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "downloading llama.cpp $TAG for $platform"
curl -fL --progress-bar -o "$tmp/llama" "$URL"
echo "$SHA256  $tmp/llama" | sha256sum --strict -c -
mkdir "$tmp/x"
mkdir -p "$res/bin" "$res/licenses"
fetched="$res/llama.files"
if [ -f "$fetched" ]; then
	while read -r f; do rm -f "$res/bin/$f"; done <"$fetched"
fi

if [ "${platform%-*}" = linux ]; then
	tar -xzf "$tmp/llama" -C "$tmp/x"
	src="$tmp/x/llama-$TAG"
	need="llama-server"
	todo="llama-server"
	while [ -n "$todo" ]; do
		next=""
		for f in $todo; do
			readelf -d "$src/$f" >"$tmp/needed"
			for lib in $(sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' "$tmp/needed"); do
				[ -e "$src/$lib" ] || continue
				case " $need " in *" $lib "*) ;; *) need="$need $lib"; next="$next $lib" ;; esac
			done
		done
		todo=$next
	done
	for f in "$src"/libggml-cpu-*.so "$src"/libggml-vulkan.so; do
		need="$need $(basename "$f")"
	done
	for f in $need; do
		cp -L "$src/$f" "$res/bin/"
	done
elif [ "${platform%-*}" = windows ]; then
	unzip -q "$tmp/llama" -d "$tmp/x"
	src="$tmp/x"
	objdump=$(command -v "$mingw-objdump" || command -v objdump) || {
		echo "needs mingw-w64's objdump" >&2
		exit 1
	}
	need="llama-server.exe"
	todo="llama-server.exe"
	while [ -n "$todo" ]; do
		next=""
		for f in $todo; do
			"$objdump" -p "$src/$f" >"$tmp/imports"
			for lib in $(awk '/DLL Name/{print $3}' "$tmp/imports"); do
				[ -f "$src/$lib" ] || continue
				case " $need " in *" $lib "*) ;; *) need="$need $lib"; next="$next $lib" ;; esac
			done
		done
		todo=$next
	done
	for f in "$src"/ggml-cpu*.dll "$src"/ggml-vulkan.dll; do
		need="$need $(basename "$f")"
	done
	for f in $need; do
		cp "$src/$f" "$res/bin/"
	done
else
	tar -xzf "$tmp/llama" -C "$tmp/x"
	src="$tmp/x/llama-$TAG"
	need="llama-server"
	todo="llama-server"
	while [ -n "$todo" ]; do
		next=""
		for f in $todo; do
			for lib in $(otool -L "$src/$f" | awk '/@rpath\//{sub("@rpath/", "", $1); print $1}'); do
				case " $need " in *" $lib "*) ;; *) need="$need $lib"; next="$next $lib" ;; esac
			done
		done
		todo=$next
	done
	for f in $need; do
		cp "$src/$f" "$res/bin/"
		xattr -c "$res/bin/$f"
	done
fi
printf '%s\n' $need >"$fetched"
scripts/package-licenses.sh "$platform"
echo "put $(echo $need | wc -w | tr -d ' ') files in $res/bin"
