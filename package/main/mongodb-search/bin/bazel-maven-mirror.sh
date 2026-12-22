#!/bin/bash
# Routes Bazel's Maven downloads through the DHI Maven proxy, the same proxy mvn/mirror@v1
# configures for mvn. rules_jvm_external fetches through Bazel's downloader, which never reads
# Maven settings, so the proxy is applied with a downloader config and a credential helper.
#
#   bazel-maven-mirror.sh <dir>
#
# Prints the Bazel flags to add, or nothing when MAVEN_USER / MAVEN_PASSWORD are absent: then,
# as with mvn/mirror@v1, the downloads use the repositories upstream declares.
# Every <host>/maven2/ URL is rewritten, with no fallback to the original host.
set -euo pipefail

dir=$1
default_proxy=https://dl.cloudsmith.io/basic/docker/dhi-maven-central/maven

if [ -z "${MAVEN_USER:-}" ] || [ -z "${MAVEN_PASSWORD:-}" ]; then
  echo "bazel-maven-mirror: no MAVEN_USER or MAVEN_PASSWORD; using upstream Maven repositories" >&2
  exit 0
fi

proxy=${DHI_MAVEN_PROXY_URL:-${default_proxy}}
while [ "${proxy%/}" != "${proxy}" ]; do
  proxy=${proxy%/}
done
case "${proxy}" in
  https://*) ;;
  *)
    echo "bazel-maven-mirror: proxy URL is not https" >&2
    exit 1
    ;;
esac
host=${proxy#https://}
host=${host%%/*}

mkdir -p "${dir}"
printf 'rewrite ^[^/]+/maven2/(.*)$ %s/$1\n' "${proxy#https://}" > "${dir}/downloader.cfg"

umask 077
printf '%s:%s' "${MAVEN_USER}" "${MAVEN_PASSWORD}" | base64 -w0 > "${dir}/maven-auth"
cat > "${dir}/credential-helper" << EOF
#!/bin/sh
cat > /dev/null
printf '{"headers":{"Authorization":["Basic %s"]}}' "\$(cat '${dir}/maven-auth')"
EOF
chmod 0700 "${dir}/credential-helper"

echo "--downloader_config=${dir}/downloader.cfg --credential_helper=${host}=${dir}/credential-helper"
