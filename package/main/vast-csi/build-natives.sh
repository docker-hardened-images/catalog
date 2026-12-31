#!/bin/bash
# Build the locked distributions that carry compiled code from their unpacked
# sdists, linking the system libraries instead of the sdists' own copies.
#
# Usage: build-natives.sh BUILD_PYTHON SRC_DIR OUT_DIR NAME...
#
# SRC_DIR/NAME holds the unpacked sdist of NAME. Each is built with
# `uv build --wheel --no-build-isolation` against BUILD_PYTHON's venv.
# GRPC_SYSTEM_RE2_ABSL=1 makes grpcio link the system re2 and abseil-cpp;
# otherwise it compiles the copies in its sdist. A Rust sdist whose Cargo.lock
# changes during the build fails, so every crate comes from the locked set.
set -euo pipefail

build_python=$1
src_dir=$2
out_dir=$3
shift 3

for name in "$@"; do
	dir="$src_dir/$name"
	test -d "$dir"
	env=()
	case "$name" in
	cffi | psutil) ;;
	pyyaml) env+=(PYYAML_FORCE_LIBYAML=1) ;;
	cryptography) env+=(OPENSSL_NO_VENDOR=1 OPENSSL_STATIC=0) ;;
	grpcio)
		env+=(GRPC_PYTHON_BUILD_SYSTEM_OPENSSL=1 GRPC_PYTHON_BUILD_SYSTEM_ZLIB=1
			GRPC_PYTHON_BUILD_SYSTEM_CARES=1 GRPC_PYTHON_BUILD_WITH_CYTHON=0
			"GRPC_PYTHON_BUILD_EXT_COMPILER_JOBS=$(nproc)")
		# setup.py reads GRPC_PYTHON_BUILD_SYSTEM_ABSL by truthiness, so "0"
		# would still select the system abseil; leave both unset instead.
		if [ "${GRPC_SYSTEM_RE2_ABSL:-0}" = 1 ]; then
			env+=(GRPC_PYTHON_BUILD_SYSTEM_RE2=1 GRPC_PYTHON_BUILD_SYSTEM_ABSL=1)
		fi
		;;
	protobuf) ;;
	*)
		echo "build-natives: no build recipe for $name" >&2
		exit 1
		;;
	esac

	locks=$(find "$dir" -name Cargo.lock -not -path '*/target/*' | sort)
	sums=""
	if [ -n "$locks" ]; then
		sums=$(sha256sum $locks)
	fi
	echo "build-natives: $name ${env[*]:-}"
	env "${env[@]}" MATURIN_PEP517_ARGS=--locked \
		uv build --wheel --no-build-isolation --python "$build_python" --out-dir "$out_dir" "$dir"
	if [ -n "$locks" ] && [ "$(sha256sum $locks)" != "$sums" ]; then
		echo "build-natives: $name rewrote its Cargo.lock" >&2
		exit 1
	fi
done
