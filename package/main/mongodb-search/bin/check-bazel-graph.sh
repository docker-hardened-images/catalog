#!/bin/bash
# Checks the Bazel graph of an already-built mongot and records the deploy jar's runtime closure.
# Run from the mongot source root, after the build, with the build's flags.
#
#   BAZEL=<bazel> BAZEL_FLAGS="<build flags>" check-bazel-graph.sh graph <expected-repos.txt>
#     Diffs the repositories that contribute source files to the shipped targets against the list,
#     and fails on any downloaded toolchain distribution in the graph or in the output base.
#   BAZEL=<bazel> BAZEL_FLAGS="<build flags>" check-bazel-graph.sh closure <dir>
#     Writes <dir>/closure.tsv (origin, coordinate, jar) for every jar on the deploy jar's runtime
#     classpath and copies each Maven jar to <dir>/jars/<group>/<artifact>-<version>[-<classifier>].jar.
#     Fails on a jar of unknown origin, and
#     on one coordinate resolved to different jars by two Maven repositories.
#   BAZEL=<bazel> check-bazel-graph.sh contains <external/relative/path> <fixed-string>
set -euo pipefail

targets="//:mongot_community_deploy.jar //:fips-jars //src/main/c:mongot_vecsim //deploy:generate_community_version_file"
binary=//:mongot_community__non_stamped

# Downloaded toolchain distributions upstream's MODULE.bazel registers. The build uses the HSP
# JDK and the local gcc instead; *_toolchain_config_repo repositories only declare toolchains.
toolchain_repos='(^|\+)(llvm_toolchain_llvm|sysroot_[^+]*|remotejdk[0-9]+_[^+]*|remote_jdk8_[^+]*|adoptium_jdk_[^+]*|python_3_[0-9]+_[^+]*|remote_java_tools_(linux|darwin|windows)[^+]*|go_sdk[^+]*|[^+]*_go_sdk|rust_[^+]*|nodejs_(linux|darwin|windows)[^+]*)$'

fail() {
  echo "check-bazel-graph: $*" >&2
  exit 1
}

bazel_() {
  "${BAZEL:?}" --batch "$@"
}

# CRC and name of every entry but the manifest, whose Target-Label names the Maven repository.
jar_entries() {
  unzip -lv "$1" | awk '$7 ~ /^[0-9a-f]{8}$/ && $8 != "META-INF/MANIFEST.MF" { print $7, $8 }' | sort
}

# Maven's own file name under a group directory, so the SBOM cataloger reads the coordinate the
# way it would from a Maven repository: group:artifact:version[:classifier] ->
# group/artifact-version[-classifier].jar.
jar_path() {
  local group artifact version classifier
  IFS=: read -r group artifact version classifier <<< "$1"
  printf '%s/%s-%s%s.jar' "${group}" "${artifact}" "${version}" "${classifier:+-${classifier}}"
}

external_dir() {
  echo "$(bazel_ info output_base 2> /dev/null)/external"
}

cmd_graph() {
  local expected=$1 labels repos ext
  labels=$(mktemp)
  repos=$(mktemp)

  # shellcheck disable=SC2086
  bazel_ cquery ${BAZEL_FLAGS:?} "deps(set(${targets}))" --output=label > "${labels}"
  [ -s "${labels}" ] || fail "cquery returned no labels"

  sed -n 's/^@@\{0,1\}\([^/]*\)\/\/.*/\1/p' "${labels}" | sort -u > "${repos}"
  if sed 's/.*+//' "${repos}" | grep -E "${toolchain_repos}" | grep -v '_toolchain_config_repo$'; then
    fail "a downloaded toolchain repository is in the graph"
  fi

  sed -n 's/^@@\{0,1\}\([^/]*\)\/\/.* (null)$/\1/p' "${labels}" | grep -v '^rules_jvm_external++' |
    sort -u > /tmp/linked-repos
  sed 's/#.*//; s/[[:space:]]*$//; /^$/d' "${expected}" | sort -u > /tmp/expected-repos
  diff -u /tmp/expected-repos /tmp/linked-repos || fail "source repositories differ from ${expected}"

  ext=$(external_dir)
  if find "${ext}" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sed 's/.*+//' |
    grep -E "${toolchain_repos}" | grep -v '_toolchain_config_repo$'; then
    fail "a toolchain distribution was downloaded"
  fi
  if find "${ext}" -mindepth 2 -maxdepth 5 -type f \( -path '*/bin/java' -o -path '*/bin/python3*' \
    -o -path '*/bin/go' -o -path '*/bin/node' -o -path '*/bin/clang*' -o -path '*/bin/rustc' \) | grep .; then
    fail "a downloaded repository holds a JDK, interpreter or compiler"
  fi
  echo "graph: $(wc -l < /tmp/linked-repos) source repositories match, no toolchain downloads"
}

cmd_closure() {
  local dir=$1 paths ext path rel origin coord group artifact version file classifier new staged target
  paths=$(mktemp)
  mkdir -p "${dir}/jars"
  : > "${dir}/closure.tsv"

  # shellcheck disable=SC2086
  bazel_ cquery ${BAZEL_FLAGS:?} "${binary}" --output=starlark \
    --starlark:expr='"\n".join([f.path for f in providers(target)["@@rules_java+//java/private:java_common.bzl%JavaRuntimeClasspathInfo"].runtime_classpath.to_list()])' \
    > "${paths}"
  [ -s "${paths}" ] || fail "cquery returned no runtime classpath"

  ext=$(bazel_ info execution_root 2> /dev/null)
  while read -r path; do
    rel=${path#bazel-out/*/bin/}
    case "${rel}" in
      external/rules_jvm_external++maven+maven/* | external/rules_jvm_external++maven+protobuf_maven/* | \
        external/rules_jvm_external++_maven+++lucene_fork_maven+lucene_fork/*)
        origin=${rel#external/}
        origin=${origin%%/*}
        origin=${origin##*+}
        rel=${rel#external/*/}
        file=${rel##*/}
        rel=${rel%/*}
        version=${rel##*/}
        rel=${rel%/*}
        artifact=${rel##*/}
        group=${rel%/*}
        group=${group//\//.}
        classifier=${file#processed_"${artifact}"-"${version}"}
        classifier=${classifier%.jar}
        classifier=${classifier#-}
        [ "${file}" != "${classifier}" ] || fail "unexpected jar name ${path}"
        coord=${group}:${artifact}:${version}${classifier:+:${classifier}}
        target=${dir}/jars/$(jar_path "${coord}")
        if [ -e "${target}" ]; then
          new=$(jar_entries "${ext}/${path}")
          staged=$(jar_entries "${target}")
          [ -n "${new}" ] && [ "${new}" = "${staged}" ] || fail "two different jars for ${coord}"
        else
          install -D -m 0644 "${ext}/${path}" "${target}"
        fi
        ;;
      external/*+io_grpc_grpc_java/* | external/*+io_grpc_grpc_proto/*)
        origin=grpc-java
        coord=-
        ;;
      external/protobuf+/*)
        origin=protobuf-java
        coord=-
        ;;
      src/*)
        origin=mongot
        coord=-
        ;;
      *) fail "runtime jar of unknown origin: ${path}" ;;
    esac
    printf '%s\t%s\t%s\n' "${origin}" "${coord}" "${path}" >> "${dir}/closure.tsv"
  done < "${paths}"

  echo "closure: $(cut -f1 "${dir}/closure.tsv" | sort | uniq -c | paste -sd' ' -)"
}

cmd_contains() {
  local path=$1 text=$2
  grep -qF -- "${text}" "$(external_dir)/${path}" || fail "${path} does not contain ${text}"
  echo "contains: ${path}: ${text}"
}

cmd=$1
shift
case "${cmd}" in
  graph) cmd_graph "$@" ;;
  closure) cmd_closure "$@" ;;
  contains) cmd_contains "$@" ;;
  *) fail "unknown command ${cmd}" ;;
esac
