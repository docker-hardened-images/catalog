#!/bin/bash
# Build the Angular UI the way upstream's Dockerfile does: the kubeflow common
# library first, then the models web app against it, from upstream's
# lockfiles. --stats-json makes webpack write dist/default/stats.json, which
# the derive frontend inventory step reads and removes.
# ${...} is not expanded here, so the definition must export:
#   SOURCE_DIR  - work dir with the kserve/models-web-app checkout
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"

APP="${SOURCE_DIR}/models-web-app"
LIB="${APP}/common/frontend/kubeflow-common-lib"
UI="${APP}/frontend"

export NG_CLI_ANALYTICS=ci
export CYPRESS_INSTALL_BINARY=0

cd "${LIB}"
npm ci --no-audit
npm run build
test -f dist/kubeflow/package.json
test -d dist/kubeflow/assets
test -d dist/kubeflow/styles

cd "${UI}"
npm ci --no-audit
mkdir -p node_modules/kubeflow
cp -a "${LIB}/dist/kubeflow/." node_modules/kubeflow/
npm run build -- --output-path=./dist/default --stats-json
test -f dist/default/index.html
test -f dist/default/3rdpartylicenses.txt
test -f dist/default/stats.json
