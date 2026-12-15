#!/usr/bin/env sh
PATH="/usr/lib/openbao-snapshot-agent/s3cmd:${PATH:-/usr/bin:/bin}"
export PATH
exec /usr/lib/openbao-snapshot-agent/bao-snapshot.sh "$@"
