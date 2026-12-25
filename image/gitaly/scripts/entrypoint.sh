#!/bin/bash
#
# From GitLab CNG v19.6.1, MIT licensed (see LICENSE in this directory):
# https://gitlab.com/gitlab-org/build/CNG/-/blob/v19.6.1/gitlab-base/scripts/entrypoint.sh

set -e

# If in RHEL / UBI images, set ENV.
# NOTICE: ubi-micro does not have grep
if [ -f /etc/redhat-release ]; then
  export HOME=/home/${GITLAB_USER}
  export USER=${GITLAB_USER}
  export USERNAME=${GITLAB_USER}
fi

# If detected "system-fips" file, enforce FIPS mode defaults.
if [ -f /etc/system-fips ]; then
  export FIPS_MODE=${FIPS_MODE-1}
  export OPENSSL_FORCE_FIPS_MODE=${OPENSSL_FORCE_FIPS_MODE-1}
  # https://www.gnutls.org/manual/html_node/FIPS140_002d2-mode.html
  export GNUTLS_FORCE_FIPS_MODE=${GNUTLS_FORCE_FIPS_MODE-3} # 1: enfoce, 3: lax, 4: log
  # Go FIPS 140-3 mode:
  # - Native-module binaries are built with GOFIPS140 set, which bakes the GODEBUG
  #   default fips140=on. No runtime opt-in is needed here.
  #   https://go.dev/doc/security/fips140#fips-140-3-mode
  # - GOLANG_FIPS is read only by legacy golang-fips (OpenSSL) builds and is inert
  #   for native-module builds; exported for rollback compatibility.
  # - Do NOT set GODEBUG=fips140=* here: any value is fatal at init to golang-fips
  #   binaries (breaks rollback), and per https://go.dev/doc/security/fips140
  #   'only' is a testing mode "not intended to be used in production" — it crashes
  #   by design on non-approved algorithms, e.g. crypto/md5 in S3 ETag/Content-MD5
  #   paths. Escalating to fips140=only must be a deliberate, QA-backed change once
  #   golang-fips rollback is no longer required.
  export GOLANG_FIPS=${GOLANG_FIPS-1}
fi

/scripts/set-config "${CONFIG_TEMPLATE_DIRECTORY}" "${CONFIG_DIRECTORY:=$CONFIG_TEMPLATE_DIRECTORY}"

if [ "${USE_TINI-1}" -eq 1 ]; then
  INIT_CMD="/usr/bin/tini --"
fi

exec ${INIT_CMD} /scripts/exec-env "$@"
