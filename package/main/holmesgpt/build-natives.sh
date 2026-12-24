#!/bin/bash
# Build every locked distribution with compiled code from its unpacked sdist.
#
# Usage: build-natives.sh BUILD_PYTHON SRC_DIR OUT_DIR NAME...
#
# SRC_DIR/NAME holds the unpacked sdist of NAME. Each is built with
# `uv build --wheel --no-build-isolation` against BUILD_PYTHON's venv, with the
# switch that makes it link the system library instead of its vendored copy.
# RDKAFKA_PREFIX, when set, is the staged private librdkafka prefix that
# confluent-kafka compiles and links against, and RDKAFKA_RUNPATH the directory
# it is installed to at runtime. A Rust sdist whose Cargo.lock changes during the
# build fails, so every crate comes from the locked set.
set -euo pipefail

build_python=$1
src_dir=$2
out_dir=$3
shift 3

for name in "$@"; do
	dir="$src_dir/$name"
	test -d "$dir"
	env=()
	settings=()
	case "$name" in
	charset-normalizer) env+=(CHARSET_NORMALIZER_USE_MYPYC=1) ;;
	confluent-kafka)
		if [ -n "${RDKAFKA_PREFIX:-}" ]; then
			env+=("CPPFLAGS=-I$RDKAFKA_PREFIX/include"
				"LDFLAGS=-L$RDKAFKA_PREFIX/lib -Wl,-rpath,$RDKAFKA_RUNPATH")
		fi
		;;
	cryptography) env+=(OPENSSL_NO_VENDOR=1) ;;
	google-crc32c) env+=(CRC32C_PURE_PYTHON=1) ;;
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
	jq) env+=(JQPY_USE_SYSTEM_LIBS=1) ;;
	lz4) env+=(PYLZ4_USE_SYSTEM_LZ4=1) ;;
	pyiceberg) env+=(CIBUILDWHEEL=1) ;;
	sqlalchemy) env+=(REQUIRE_SQLALCHEMY_CEXT=1) ;;
	tokenizers) env+=(RUSTONIG_SYSTEM_LIBONIG=1) ;;
	zstandard) settings+=(-C--build-option=--system-zstd -C--build-option=--no-cffi-backend) ;;
	zstd) env+=(ZSTD_EXTERNAL=1) ;;
	esac

	locks=$(find "$dir" -name Cargo.lock -not -path '*/target/*' | sort)
	sums=""
	if [ -n "$locks" ]; then
		sums=$(sha256sum $locks)
	fi
	echo "build-natives: $name ${env[*]:-} ${settings[*]:-}"
	env "${env[@]}" MATURIN_PEP517_ARGS=--locked \
		uv build --wheel --no-build-isolation --python "$build_python" \
		--out-dir "$out_dir" "${settings[@]}" "$dir"
	if [ -n "$locks" ] && [ "$(sha256sum $locks)" != "$sums" ]; then
		echo "build-natives: $name rewrote its Cargo.lock" >&2
		exit 1
	fi
done
