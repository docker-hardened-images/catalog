#!/bin/bash
# Shared build for the debian-13 and alpine-3.24 leaves. Expects, exported by the
# definition pipeline (frontend vars are not expanded inside this file):
#   SOURCE_DIR - parent of the sorry-cypress checkout
#   TARGET_DIR - package root, the payload lands at usr/lib/nodejs/sorry-cypress-director
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"

cd "${SOURCE_DIR}/sorry-cypress"

# Upstream's Dockerfile copies only these four workspace packages into its build. A
# root production install with api and dashboard present would ship React and MUI.
rm -rf packages/api packages/dashboard

# pm2 wraps the service upstream; the hardened image runs node directly.
# @azure/identity, graphql and clone-deep are declared but imported by no source file.
node -e '
  const fs = require("fs");
  const file = "packages/director/package.json";
  const pkg = JSON.parse(fs.readFileSync(file, "utf8"));
  for (const d of ["pm2", "@azure/identity", "graphql", "clone-deep"]) delete pkg.dependencies[d];
  fs.writeFileSync(file, JSON.stringify(pkg, null, 2) + "\n");
'

# Root yarn resolutions pin vulnerable transitive dependencies. Each pin stays inside
# the range its dependents declare, except axios (director declares ^0.21.3), qs
# (express declares ~6.15.1), the form-data 3.x copy under @types/node-fetch, and
# decode-uri-component (query-string declares ^0.2.2; 0.5.1 keeps the single-function API).
# uuid, fast-xml-parser, node-forge, typescript, mongodb, @types/node, semver and the Octokit packages
# (@octokit/rest, auth-app, request, endpoint, request-error) are pinned by the yarn/bump@v2 step in
# patch/yarn-bumps.json, which runs before this script. The reporter's @octokit/rest and auth-app are
# workspace dependencies of packages/director, so they take a workspace-wide resolution rather than a direct yarn add.
node -e '
  const fs = require("fs");
  const pkg = JSON.parse(fs.readFileSync("package.json", "utf8"));
  Object.assign(pkg.resolutions, {
    // CVE-2023-45857, CVE-2025-27152, CVE-2025-62718, CVE-2026-25639, CVE-2026-40175,
    // CVE-2026-42033, CVE-2026-42034, CVE-2026-42035, CVE-2026-42036, CVE-2026-42038,
    // CVE-2026-42039, CVE-2026-42040, CVE-2026-42041, CVE-2026-42042, CVE-2026-42043,
    // CVE-2026-44486, CVE-2026-44487, CVE-2026-44490, CVE-2026-44492, CVE-2026-44495,
    // CVE-2026-44496, CVE-2026-67316, CVE-2026-67319, CVE-2026-101909, CVE-2026-101902
    "axios": "0.34.0",
    // CVE-2024-29041, CVE-2024-43796 and, through its send, serve-static and cookie,
    // CVE-2024-43799, CVE-2024-43800, CVE-2024-47764
    "express": "4.22.2",
    // CVE-2024-45590, CVE-2026-12590, CVE-2026-111181
    "body-parser": "1.20.9",
    // CVE-2024-45296, CVE-2024-52798, CVE-2026-4867
    "express/path-to-regexp": "0.1.13",
    // CVE-2025-15284, CVE-2026-2391, CVE-2026-82417, CVE-2026-110816
    "qs": "6.16.1",
    // CVE-2025-7783, CVE-2026-12143
    "form-data": "4.0.6",
    // CVE-2025-13465, CVE-2026-2950, CVE-2026-4800
    "lodash": "4.18.1",
    // CVE-2026-45822, CVE-2026-118664
    "decode-uri-component": "0.5.1",
    // CVE-2021-43138
    "async": "3.2.6",
    // CVE-2025-9287
    "cipher-base": "1.0.7",
    // CVE-2025-9288
    "sha.js": "2.4.12",
    // CVE-2025-6545, CVE-2025-6547, CVE-2026-102414
    "pbkdf2": "3.1.7",
    // CVE-2026-90711 (express ~2.0.7 allows 2.0.8)
    "proxy-addr": "2.0.8",
    // CVE-2024-42459, CVE-2024-42460, CVE-2024-42461, CVE-2024-48948, CVE-2024-48949
    "elliptic": "6.6.1",
    // CVE-2023-46234
    "browserify-sign": "4.2.6",
    // CVE-2023-26159, CVE-2024-28849, CVE-2026-111755, CVE-2026-111756, CVE-2026-116689
    "follow-redirects": "1.16.2",
    // CVE-2022-23539, CVE-2022-23540, CVE-2022-23541: jsonwebtoken is no longer in the production tree. Its only
    // consumer was universal-github-app-jwt 1.x, which @octokit/auth-app 7 replaces with 2.x (no dependencies).
    // The absence is asserted with the other removed packages below.
    // CVE-2025-65945
    "jws": "4.0.1",
    // CVE-2026-2739: bump the ^4 bn.js tree to 4.12.5, keep browserify-sign on its own 5.2.5 (already >= 5.2.3).
    "bn.js": "4.12.5",
    "browserify-sign/bn.js": "5.2.5",
    // CVE-2026-3449
    "@tootallnate/once": "2.0.1",
    // CVE-2017-16137: the vulnerable 4.x debug copies are under the proxy agents and retry-request; yarn v1 scoped keys do not reach them, so bump all debug to 4.4.3 (the express-family 2.6.9 copies are already fixed and move up harmlessly).
    "debug": "4.4.3"
  });
  fs.writeFileSync("package.json", JSON.stringify(pkg, null, 2) + "\n");
'

# uuid 11 no longer exports the uuid/v4 subpath the director imports; use the named export
# the logger package already uses. The guard fails the build if upstream changes the import.
grep -qxF "import uuid from 'uuid/v4';" packages/director/src/lib/hash.ts
sed -i "s#^import uuid from 'uuid/v4';#import { v4 as uuid } from 'uuid';#" packages/director/src/lib/hash.ts
test -z "$(grep -rn "uuid/v4" packages/*/src)"

# mongodb 7.9.0 (CVE-2026-126837 and CVE-2026-126835 fix) is pinned by patch/yarn-bumps.json. The 7.x API migration of the
# mongo and director sources is applied by patch@v1 steps in the pipeline (patch/mongodb-7.patch and
# patch/run-timeout-sweep.patch) before this script runs, so the source is already migrated here.

# minio 7.0.33 declares engines node >8 <=19 and yarn refuses to install it on
# nodejs-24. The payload is pure JavaScript, so the engines check is bypassed.
# minio 7.1.4 lifts the cap but its typings break the director tsc type-check.
rm -rf node_modules packages/*/node_modules
yarn install --non-interactive --ignore-engines --network-timeout 600000
test -x node_modules/esbuild/bin/esbuild

# TypeScript 5.9 (needed for the uuid 11 typings) rejects the unconstrained type parameter that getCollection<T>
# passes into db.collection (TS2344). patch/mongodb-7.patch adds the constraint to that one line. skipLibCheck would
# also stop checking this package's own .d.ts files, so it stays unset. The workspace sources and
# screenshots/minio/types.d.ts are still fully type-checked.
test "$(node -p 'require("typescript/package.json").version')" = 5.9.3
test "$(node -p 'require("mongodb/package.json").version')" = 7.9.0
test "$(node -p 'require("@types/node/package.json").version')" = 18.19.130

# @octokit/rest 21 and @octokit/auth-app 7 are ESM-only, and so are their own @octokit/* and helper dependencies. Jest
# 27 loads CommonJS by default, so the director's test suite runs these files through babel-jest with preset-env. The
# list below is the ESM-only set resolved for those two majors. The upstream jest.config.js is asserted before it is
# replaced; only the transform lines are added.
test "$(cat packages/director/jest.config.js)" = "$(printf "module.exports = {\n  testPathIgnorePatterns: ['dist'],\n};")"
cat > packages/director/jest.config.js <<'EOF'
module.exports = {
  testPathIgnorePatterns: ['dist'],
  transform: {
    '/node_modules/(@octokit|before-after-hook|toad-cache|universal-github-app-jwt|universal-user-agent)/.+\\.js$': [
      'babel-jest',
      { babelrc: false, configFile: false, presets: [['@babel/preset-env', { targets: { node: 'current' } }]] },
    ],
    '\\.[jt]sx?$': 'babel-jest',
  },
  transformIgnorePatterns: [
    '/node_modules/(?!(@octokit|before-after-hook|toad-cache|universal-github-app-jwt|universal-user-agent)/)',
  ],
  // universal-github-app-jwt 2 picks its Node crypto module through a package "imports" entry, which Jest 27 does not
  // resolve. Node resolves the same entry to lib/crypto-node.js at runtime; the test maps it to that file.
  moduleNameMapper: {
    '^#crypto$': 'universal-github-app-jwt/lib/crypto-node.js',
  },
};
EOF
node -e 'require("./packages/director/jest.config.js")'

yarn workspace @sorry-cypress/common build
yarn workspace @sorry-cypress/mongo build
yarn workspace @sorry-cypress/logger build
yarn workspace @sorry-cypress/director build
yarn workspace @sorry-cypress/director test

# A relink over the dev tree leaves dangling .bin links, so the prod install starts clean.
rm -rf node_modules packages/*/node_modules
yarn install --production --non-interactive --ignore-engines --network-timeout 600000
rm -f node_modules/.yarn-integrity

for d in pm2 typescript @babel/core @babel/cli jest esbuild turbo husky wsrun eslint @azure/identity graphql clone-deep jsonwebtoken; do
  test -z "$(find . -path "*/node_modules/${d}" -not -path '*/.cache/*')"
done
test ! -e node_modules/.bin/pm2-runtime
# the vulnerable copies these resolutions target must be gone (multiple versions coexist per name)
for bad in bn.js@4.12.0 debug@4.2.0; do
  n="${bad%@*}"; v="${bad##*@}"
  test -z "$(find . -path "*/node_modules/${n}/package.json" -exec node -p "require(process.argv[1]).version" {} \; | grep -x "${v}")"
done

for pin in axios@0.34.0 express@4.22.2 body-parser@1.20.9 path-to-regexp@0.1.13 qs@6.16.1 form-data@4.0.6 node-forge@1.4.4 lodash@4.18.1 fast-xml-parser@5.12.1 uuid@11.1.1 async@3.2.6 cipher-base@1.0.7 sha.js@2.4.12 pbkdf2@3.1.7 proxy-addr@2.0.8 elliptic@6.6.1 browserify-sign@4.2.6 follow-redirects@1.16.2 universal-github-app-jwt@2.2.2 jws@4.0.1 @octokit/rest@21.1.1 @octokit/auth-app@7.2.1 @octokit/request@9.2.4 @octokit/endpoint@10.1.4 @octokit/request-error@6.1.8 @octokit/plugin-paginate-rest@11.6.0 @tootallnate/once@2.0.1 decode-uri-component@0.5.1 semver@7.8.6; do
  name="${pin%@*}"
  want="${pin##*@}"
  found="$(find . -path "*/node_modules/${name}/package.json" -exec node -p "require(process.argv[1]).version" {} \; | sort -u | tr '\n' ' ')"
  test "${found}" = "${want} "
done


dest="${TARGET_DIR}/usr/lib/nodejs/sorry-cypress-director"
mkdir -p "${dest}/packages"
cp -a node_modules package.json "${dest}/"
for p in common mongo logger director; do
  mkdir -p "${dest}/packages/${p}"
  cp -a "packages/${p}/dist" "packages/${p}/package.json" "${dest}/packages/${p}/"
  if [ -d "packages/${p}/node_modules" ]; then cp -a "packages/${p}/node_modules" "${dest}/packages/${p}/"; fi
done
find "${dest}" -type d \( -name __tests__ -o -name .github -o -name example -o -name examples -o -name doc -o -name docs \) -prune -exec rm -rf {} +
# test and tests only inside node_modules; the common package requires its own dist/tests module at runtime
find "${dest}" -type d -path '*/node_modules/*' \( -name test -o -name tests \) -prune -exec rm -rf {} +
find "${dest}" -type f \( -name '*.map' -o -name '*.ts' -o -name '*.md' -o -name '*.markdown' \) -delete
test -z "$(find "${dest}" -path '*/.aws/*')"
test -z "$(find "${dest}" -xtype l)"
node -e "require('${dest}/packages/common'); require('${dest}/packages/mongo'); require('${dest}/packages/logger')"
node --check "${dest}/packages/director/dist/index.js"

# The out-of-range decode-uri-component 0.5.0 must still decode for its query-string consumer.
node -e '
  const dec = require("'"${dest}"'/node_modules/decode-uri-component");
  const f = dec.default || dec;
  if (f("a%20b") !== "a b") throw new Error("decode-uri-component 0.5.0 broke decoding");
'

# The hook reporters call axios({method, url, headers, data}); prove the pinned
# axios completes that request against a loopback listener.
node -e '
  const http = require("http");
  const axios = require(process.argv[1] + "/node_modules/axios");
  const srv = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => { body += c; });
    req.on("end", () => { res.setHeader("content-type", "application/json"); res.end(body); });
  });
  srv.listen(0, "127.0.0.1", async () => {
    const url = "http://127.0.0.1:" + srv.address().port + "/hook";
    try {
      const r = await axios({ method: "post", url, headers: { "content-type": "application/json" }, data: { ok: true } });
      if (r.status !== 200 || r.data.ok !== true) throw new Error("unexpected response " + r.status);
    } finally { srv.close(); }
  });
' "${dest}"

# Use the GitHub reporter's Octokit/auth-app wiring with the packaged dependencies. The fixture
# checks that App authentication obtains an installation token and uses it for both status requests.
node -e '
  const assert = require("node:assert/strict");
  const { generateKeyPairSync } = require("node:crypto");
  const http = require("node:http");
  // @octokit/rest 21, @octokit/auth-app 7 and @octokit/request-error 6 are ESM-only and expose no main entry: resolve them
  // by package name through their exports map, as the reporter does, rather than by directory path.
  const packaged = require("node:module").createRequire(process.argv[1] + "/package.json");
  const { Octokit } = packaged("@octokit/rest");
  const { createAppAuth } = packaged("@octokit/auth-app");
  const { RequestError } = packaged("@octokit/request-error");
  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
  });
  const seen = [];
  const srv = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => { body += c; });
    req.on("end", () => {
      seen.push([req.method, req.url, req.headers.authorization]);
      res.setHeader("content-type", "application/json");
      if (req.url === "/app/installations/456/access_tokens") {
        res.statusCode = 201;
        res.end(JSON.stringify({ token: "fixture-token", expires_at: new Date(Date.now() + 3600000).toISOString() }));
        return;
      }
      if (req.url.endsWith("/statuses/rejected")) {
        res.statusCode = 422;
        res.end(JSON.stringify({ message: "Validation Failed" }));
        return;
      }
      res.statusCode = 201;
      res.end(JSON.stringify({ state: JSON.parse(body).state }));
    });
  });
  srv.listen(0, "127.0.0.1", async () => {
    const octokit = new Octokit({
      baseUrl: "http://127.0.0.1:" + srv.address().port,
      authStrategy: createAppAuth,
      auth: { appId: 123, installationId: 456, privateKey },
    });
    const params = { owner: "sorry-cypress", repo: "director", state: "success", context: "check" };
    try {
      const ok = await octokit.repos.createCommitStatus({ ...params, sha: "accepted" });
      assert.equal(ok.status, 201);
      assert.equal(ok.data.state, "success");
      await assert.rejects(octokit.repos.createCommitStatus({ ...params, sha: "rejected" }),
        (error) => error instanceof RequestError && error.status === 422);
      assert.deepEqual(seen[0].slice(0, 2), ["POST", "/app/installations/456/access_tokens"]);
      assert.match(seen[0][2], /^bearer [\w-]+\.[\w-]+\.[\w-]+$/i);
      assert.deepEqual(seen.slice(1), [
        ["POST", "/repos/sorry-cypress/director/statuses/accepted", "token fixture-token"],
        ["POST", "/repos/sorry-cypress/director/statuses/rejected", "token fixture-token"],
      ]);
      console.log("packaged GitHub App auth: exchanged JWT for installation token, got 201 and RequestError 422");
    } catch (e) {
      console.error(e);
      process.exitCode = 1;
    } finally {
      srv.close();
    }
  });
' "${dest}"

# minio 7.0.33 is the only consumer of fast-xml-parser, which the resolutions move outside the range
# minio declares (^4.1.3). The packaged screenshots driver (driver.getScreenshotsUploadUrls) signs a
# .png PUT URL through minio's presignedPutObject, which first runs the bucket-location lookup. A
# loopback S3 fixture answers that lookup with eu-west-2, and the returned screenshot URL must carry
# that region in its credential scope.
node -e '
  const http = require("http");
  const dir = process.argv[1];
  let locationRequests = 0;
  const srv = http.createServer((req, res) => {
    if (req.method === "GET" && req.url.includes("location")) {
      locationRequests += 1;
      res.setHeader("content-type", "application/xml");
      res.end("<?xml version=\"1.0\" encoding=\"UTF-8\"?><LocationConstraint xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\">eu-west-2</LocationConstraint>");
      return;
    }
    res.statusCode = 500;
    res.end();
  });
  srv.listen(0, "127.0.0.1", async () => {
    Object.assign(process.env, {
      MINIO_ENDPOINT: "127.0.0.1",
      MINIO_PORT: String(srv.address().port),
      MINIO_USESSL: "false",
      MINIO_BUCKET: "sorry-cypress",
      MINIO_ACCESS_KEY: "testaccesskey",
      MINIO_SECRET_KEY: "testsecretkey",
    });
    try {
      const { driver } = require(dir + "/packages/director/dist/screenshots/minio.driver.js");
      const [shot] = await driver.getScreenshotsUploadUrls("instance-1", {
        screenshots: [{ screenshotId: "shot-1" }],
      });
      const scope = new URL(shot.uploadUrl).searchParams.get("X-Amz-Credential").split("/");
      if (locationRequests !== 1) throw new Error("expected one bucket-location request, saw " + locationRequests);
      if (shot.screenshotId !== "shot-1") throw new Error("screenshot id not returned: " + shot.screenshotId);
      if (scope[2] !== "eu-west-2") throw new Error("screenshot upload URL signed for region " + scope[2]);
    } catch (e) {
      console.error(e);
      process.exitCode = 1;
    } finally {
      srv.close();
    }
  });
' "${dest}"

# Driver 7 follows the member addresses a replica-set seed advertises. The seed here answers the handshake as a
# primary whose advertised member does not resolve. The plain driver must fail on that member (negative control);
# the packaged initMongoNoIndexes must still ping through the single seed with both obsolete URI flags present.
# Run the fixture over TLS to check legacy sslCA, then require a trusted client certificate and use an encrypted
# split key to exercise sslCert, sslKey and sslPass through the same initializer.
check_mongo_seed() {
node -e '
  const assert = require("node:assert/strict");
  const { X509Certificate } = require("node:crypto");
  const fs = require("node:fs");
  const net = require("net");
  const tls = require("node:tls");
  const [, dest, ca, key, clientCert, clientKey, passphrase] = process.argv;
  const clientCredentials = clientCert && {
    cert: fs.readFileSync(clientCert),
    key: fs.readFileSync(clientKey),
    passphrase,
  };
  const expectedPeer = clientCredentials && new X509Certificate(clientCredentials.cert).fingerprint256;
  const { BSON, MongoClient, ObjectId } = require(dest + "/node_modules/mongodb");
  const ADVERTISED = "member.unreachable.invalid:27017";
  const hello = () => ({
    ok: 1, helloOk: true, ismaster: true, isWritablePrimary: true,
    setName: "rs0", setVersion: 1, electionId: new ObjectId("7fffffff0000000000000001"),
    hosts: [ADVERTISED], me: ADVERTISED, primary: ADVERTISED,
    minWireVersion: 0, maxWireVersion: 21, logicalSessionTimeoutMinutes: 30,
    localTime: new Date(), connectionId: 1, readOnly: false,
  });
  let appName;
  const respond = (cmd) => {
    if ("hello" in cmd || "isMaster" in cmd || "ismaster" in cmd) {
      if (cmd.client?.application) appName = cmd.client.application.name;
      return hello();
    }
    return { ok: 1 };
  };
  const frame = (responseTo, opCode, payload) => {
    const head = Buffer.alloc(16);
    head.writeInt32LE(16 + payload.length, 0);
    head.writeInt32LE(0, 4);
    head.writeInt32LE(responseTo, 8);
    head.writeInt32LE(opCode, 12);
    return Buffer.concat([head, payload]);
  };
  // OP_REPLY answers the legacy OP_QUERY handshake; OP_MSG answers every command after it.
  const opReply = (responseTo, doc) => {
    const head = Buffer.alloc(20);
    head.writeInt32LE(1, 16);
    return frame(responseTo, 1, Buffer.concat([head, Buffer.from(BSON.serialize(doc))]));
  };
  const opMsg = (responseTo, doc) => frame(responseTo, 2013, Buffer.concat([Buffer.alloc(5), Buffer.from(BSON.serialize(doc))]));
  const onConnection = (sock) => {
    sock.on("error", () => {});
    if (expectedPeer && (!sock.authorized || sock.getPeerCertificate().fingerprint256 !== expectedPeer)) {
      sock.destroy();
      return;
    }
    let pending = Buffer.alloc(0);
    sock.on("data", (chunk) => {
      pending = Buffer.concat([pending, chunk]);
      while (pending.length >= 16 && pending.length >= pending.readInt32LE(0)) {
        const msg = pending.subarray(0, pending.readInt32LE(0));
        pending = pending.subarray(msg.length);
        const requestId = msg.readInt32LE(4);
        const opCode = msg.readInt32LE(12);
        if (opCode === 2004) {
          const name = msg.indexOf(0, 20) + 1;
          sock.write(opReply(requestId, respond(BSON.deserialize(msg.subarray(name + 8)))));
        } else if (opCode === 2013) {
          sock.write(opMsg(requestId, respond(BSON.deserialize(msg.subarray(21)))));
        } else {
          sock.destroy();
          return;
        }
      }
    });
  };
  const server = ca
    ? tls.createServer({
        cert: fs.readFileSync(ca),
        key: fs.readFileSync(key),
        ca: fs.readFileSync(ca),
        requestCert: Boolean(expectedPeer),
        rejectUnauthorized: true,
        minVersion: "TLSv1.3",
      }, onConnection)
    : net.createServer(onConnection);
  const assertCannotConnect = async (uri, options, expected) => {
    const control = new MongoClient(uri, { serverSelectionTimeoutMS: 3000, ...options });
    try {
      await assert.rejects(control.connect(), expected);
    } finally {
      await control.close();
    }
  };
  const run = async (uri) => {
    if (ca) {
      const options = { tls: true, directConnection: true };
      await assertCannotConnect(uri, { ...options, ...clientCredentials }, /self-signed certificate/i);
      if (clientCredentials) {
        await assertCannotConnect(uri, { ...options, tlsCAFile: ca }, /certificate required/i);
      }
    } else {
      await assertCannotConnect(uri, {}, { name: "MongoServerSelectionError" });
    }
    delete process.env.MONGODB_TLS;
    process.env.MONGODB_URI = uri + "?useNewUrlParser=TRUE&appName=legacy%20director&useUnifiedTopology=False&serverSelectionTimeoutMS=5000";
    if (ca) {
      process.env.MONGODB_TLS = "true";
      process.env.MONGODB_URI += "&sslCA=" + encodeURIComponent(ca);
    }
    if (clientCredentials) {
      process.env.MONGODB_URI += "&ssl%43ert=" + encodeURIComponent(clientCert)
        + "&SSLKEY=" + encodeURIComponent(clientKey) + "&sslPass=" + encodeURIComponent(passphrase);
    }
    appName = undefined;
    const { initMongoNoIndexes, getMongoDB } = require(dest + "/packages/mongo");
    await initMongoNoIndexes();
    const pong = await getMongoDB().command({ ping: 1 });
    if (pong.ok !== 1) throw new Error("ping through single seed returned " + JSON.stringify(pong));
    if (appName !== "legacy director") throw new Error("URI appName not preserved: " + appName);
    console.log(expectedPeer
      ? "legacy sslCert/sslKey/sslPass: mutually authenticated MongoDB ping ok; missing client certificate rejected"
      : ca
      ? "legacy sslCA: certificate-verified MongoDB ping ok; untrusted control rejected"
      : "single seed with mixed-case legacy URI flags and advertised unreachable member: ping ok, appName preserved");
  };
  server.listen(0, "127.0.0.1", () => {
    const uri = "mongodb://127.0.0.1:" + server.address().port + "/sorry-cypress";
    run(uri).then(
      () => process.exit(0),
      (e) => {
        console.error(e);
        process.exit(1);
      }
    );
  });
' "${dest}" "$@"
}

check_mongo_seed
mongo_tls_fixture="$(mktemp -d)"
trap 'rm -rf "${mongo_tls_fixture}"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=localhost' \
  -addext 'subjectAltName=IP:127.0.0.1' -addext 'basicConstraints=critical,CA:TRUE' \
  -keyout "${mongo_tls_fixture}/key.pem" -out "${mongo_tls_fixture}/RootCA.pem"
check_mongo_seed "${mongo_tls_fixture}/RootCA.pem" "${mongo_tls_fixture}/key.pem"
fixture_passphrase='Fixture+Pass&Case'
openssl req -new -newkey rsa:2048 -subj '/CN=director' -passout "pass:${fixture_passphrase}" \
  -keyout "${mongo_tls_fixture}/Client Key+.pem" -out "${mongo_tls_fixture}/client.csr"
openssl x509 -req -days 1 -in "${mongo_tls_fixture}/client.csr" \
  -CA "${mongo_tls_fixture}/RootCA.pem" -CAkey "${mongo_tls_fixture}/key.pem" -set_serial 2 \
  -out "${mongo_tls_fixture}/Client Cert+.pem"
check_mongo_seed "${mongo_tls_fixture}/RootCA.pem" "${mongo_tls_fixture}/key.pem" \
  "${mongo_tls_fixture}/Client Cert+.pem" "${mongo_tls_fixture}/Client Key+.pem" "${fixture_passphrase}"

# Check that legacy URI cleanup preserves unrelated option bytes, and that the single-seed default
# leaves explicit topology options to the driver. Use its parser as the topology oracle.
node -e '
  const assert = require("node:assert/strict");
  const dest = process.argv[1];
  const { MongoClient } = require(dest + "/node_modules/mongodb");
  const { normalizeLegacyMongoUri, singleSeedNeedsDirectConnection } = require(dest + "/packages/mongo");

  const base = "mongodb://user:p%40ss@db:27017/db%40name";
  assert.equal(normalizeLegacyMongoUri(base), base);
  assert.equal(normalizeLegacyMongoUri(base + "?useNewUrlParser=true&useUnifiedTopology=true"), base);
  assert.equal(normalizeLegacyMongoUri(base + "?useNewUrlParser=TRUE&useUnifiedTopology=True"), base);
  assert.equal(normalizeLegacyMongoUri(base + "?useNewUrlParser=false&useUnifiedTopology=false"), base);
  assert.equal(
    normalizeLegacyMongoUri(base + "?appName=legacy@director%40team&readPreferenceTags=dc%3Aa&readPreferenceTags=dc%3Ab"),
    base + "?appName=legacy%40director%40team&readPreferenceTags=dc%3Aa&readPreferenceTags=dc%3Ab"
  );
  assert.equal(
    normalizeLegacyMongoUri(base + "?readPreferenceTags=dc%3Aa&USE%4EewUrlParser=%46aLsE&readPreferenceTags=dc%3Ab&direct%43onnection=false"),
    base + "?readPreferenceTags=dc%3Aa&readPreferenceTags=dc%3Ab&direct%43onnection=false"
  );
  const srv = "mongodb+srv://cluster.example.net/?tls=true";
  assert.equal(normalizeLegacyMongoUri(srv + "&useUnifiedTopology=true"), srv);
  const unsupported = base + "?useNewUrlParser=other&useUnifiedTopology=1";
  assert.equal(normalizeLegacyMongoUri(unsupported), unsupported);
  assert.throws(() => new MongoClient(unsupported), { name: "MongoParseError" });
  console.log("legacy MongoDB URI flags: true and false spellings removed, unrelated option bytes preserved");

  // The driver is the oracle: it reads the same URI and reports the hosts and options it parsed.
  const parsed = (uri) => new MongoClient(uri).options;
  const failures = [];
  const check = (uri, want, hostCount, why) => {
    const got = singleSeedNeedsDirectConnection(uri);
    if (got !== want) failures.push(uri + " -> " + got + ", want " + want + " (" + why + ")");
    if (hostCount !== null) {
      const hosts = parsed(uri).hosts.length;
      if (hosts !== hostCount) failures.push(uri + " driver parsed " + hosts + " host(s), want " + hostCount);
    }
  };

  // Implicit single seed: the 3.6 default applies.
  for (const uri of [
    "mongodb://db:27017",
    "mongodb://user:p%40ss@db:27017/sorry-cypress",
    "mongodb://user:p%40ss@db:27017/db%40name",
    "mongodb://db:27017/?authSource=admin",
    "mongodb://db:27017/?auth%53ource=admin",
    "mongodb://db",
    "mongodb://localhost:27017",
    "mongodb://db:27017/?authSource=admin&tls=true",
  ]) check(uri, true, 1, "implicit single seed");

  // Explicit topology options, plain and percent-encoded: left to the driver.
  const values = { replicaSet: "rs0", directConnection: "false", loadBalanced: "true" };
  const encodeFirst = (name) => "%" + name.charCodeAt(0).toString(16).toUpperCase().padStart(2, "0") + name.slice(1);
  for (const name of Object.keys(values)) {
    for (const spelled of [name, name.toLowerCase(), name.toUpperCase(), encodeFirst(name)]) {
      const uri = "mongodb://db:27017/?" + spelled + "=" + values[name];
      check(uri, false, 1, "explicit " + name);
      const opts = parsed(uri);
      if (name === "replicaSet" && opts.replicaSet !== "rs0") failures.push(uri + " driver replicaSet " + opts.replicaSet);
      if (name === "loadBalanced" && opts.loadBalanced !== true) failures.push(uri + " driver loadBalanced " + opts.loadBalanced);
    }
  }
  check("mongodb://db:27017/?direct%43onnection=true", false, 1, "encoded directConnection=true");
  check("mongodb://db:27017/?directConnection=%74rue", false, 1, "encoded value");
  if (parsed("mongodb://db:27017/?directConnection=%74rue").directConnection !== true) failures.push("driver did not read encoded value");

  // Multi-host, including an @ in the database path: the driver reads two seeds, so the default must not apply.
  check("mongodb://a:27017,b:27017", false, 2, "multi-host");
  check("mongodb://a:27017,b:27017/?authSource=admin", false, 2, "multi-host");
  check("mongodb://db-a:27017,db-b:27017/?appName=director@team", false, null, "@ in query is not userinfo");
  check("mongodb://user:p%40ss@a,b/db@name", false, 2, "multi-host with @ in database path");
  check("mongodb://user:p%40ss@a:27017,b:27017/?replicaSet=rs0", false, 2, "multi-host with replicaSet");
  const named = parsed("mongodb://user:p%40ss@a,b/db@name");
  if (named.dbName !== "db@name") failures.push("driver dbName " + named.dbName);

  // SRV: left to the driver (the driver resolves hosts at connect time, so no host count here).
  check("mongodb+srv://cluster.example.net/", false, null, "srv");

  if (failures.length) {
    console.error(failures.join("\n"));
    process.exit(1);
  }
  console.log("single-seed decision: implicit, plain and encoded explicit, multi-host and srv cases as expected");
' "${dest}"

# Verify the packaged initializer's URI options with the real driver parser at its connect boundary.
node -e '
  const assert = require("node:assert/strict");
  const fs = require("node:fs");
  const mongo = require.resolve(process.argv[1] + "/packages/mongo");
  const { MongoClient } = require(require.resolve("mongodb", { paths: [mongo] }));
  const originalConnect = MongoClient.connect;
  let parsed;
  MongoClient.connect = (uri, options) => {
    const client = new MongoClient(uri, options);
    parsed = client.options;
    return client;
  };
  const init = async (uri, env) => {
    process.env.MONGODB_URI = uri;
    delete process.env.MONGODB_TLS;
    if (env !== undefined) process.env.MONGODB_TLS = env;
    delete require.cache[mongo];
    parsed = undefined;
    await require(mongo).initMongoNoIndexes();
    assert.ok(parsed, "initializer must call MongoClient.connect");
    return parsed;
  };
  const base = "mongodb://db:27017/sorry-cypress";
  const srv = "mongodb+srv://cluster.example.net/sorry-cypress";
  const caOption = "tlsCAFile=%2Ftmp%2FRootCA.pem";
  (async () => {
    try {
      for (const appName of ["director@team", "director%40team"]) {
        const options = await init(`mongodb://db-a:27017,db-b:27017/?appName=${appName}`);
        assert.deepEqual(options.hosts.map(String), ["db-a:27017", "db-b:27017"]);
        assert.equal(options.appName, "director@team");
        assert.equal(options.directConnection, false);
      }
      console.log("packaged MongoDB URI: both seeds and appName director@team preserved without userinfo");
      for (const [query, expected] of [
        ["poolSize=20", { maxPoolSize: 20 }],
        ["minSize=2", { minPoolSize: 2 }],
        ["POOL%53IZE=%32%30&minSize=2", { maxPoolSize: 20, minPoolSize: 2 }],
        ["poolSize=20&max%50oolSize=30&minSize=2", { maxPoolSize: 30, minPoolSize: 2 }],
        ["MINPOOLSIZE=4&poolSize=20&minSize=2", { maxPoolSize: 20, minPoolSize: 4 }],
      ]) {
        const options = await init(`${base}?${query}`);
        for (const [name, value] of Object.entries(expected)) {
          assert.equal(options[name], value, `${query} should set ${name}`);
        }
      }
      console.log("packaged MongoDB pool sizes: legacy names mapped and modern names take precedence");
      for (const keepAlive of ["keepAlive=true", "KEEP%41LIVE=%54rUe"]) {
        const options = await init(`${base}?${keepAlive}&appName=legacy%20director`);
        assert.equal(options.appName, "legacy director");
      }
      for (const keepAlive of ["keepAlive=false", "keepAlive=invalid"]) {
        await assert.rejects(init(`${base}?${keepAlive}`), { name: "MongoParseError" });
      }
      console.log("packaged MongoDB keepalive: redundant true accepted, other values still rejected");
      for (const [uri, env, tls] of [
        [base, undefined, false],
        [base + "?ssl=true", undefined, true],
        [base + "?tls=true", "false", true],
        [base + "?SSL=%54rUe&tls=true", undefined, true],
        [base + "?tls=true&tls=true", undefined, true],
        [base + "?ssl=true&SSL=%54rUe", undefined, true],
        [base + "?tls=true&ssl=true&t%6Cs=TRUE&ssl=true", "true", true],
        [base + "?tls=false&tls=false&ssl=false&ssl=FALSE", undefined, false],
        [base + "?tls=false&tls=false", "true", true],
        [base + "?ssl=false", undefined, false],
        [base + "?tls=false", undefined, false],
        [base + "?ssl=false&tls=false&appName=tlsCAFile", undefined, false],
        [base, "true", true],
        [base + "?ssl=false&tls=false", "true", true],
        [base + "?" + caOption, "false", true],
        [base + "?" + caOption + "&ssl=false", "true", true],
        [srv, undefined, true],
        [srv + "?tls=false", undefined, false],
      ]) {
        const options = await init(uri, env);
        assert.equal(Boolean(options.tls), tls, `${uri} (MONGODB_TLS=${env})`);
      }
      for (const [query, option, expected] of [
        [caOption, "tlsCAFile", "/tmp/RootCA.pem"],
        ["TLS%43AFile=%2Ftmp%2FRootCA.pem", "tlsCAFile", "/tmp/RootCA.pem"],
        ["sslCA=%2Ftmp%2FRootCA.pem", "tlsCAFile", "/tmp/RootCA.pem"],
        ["SSL%43A=%2Ftmp%2FRoot%2BCA.pem", "tlsCAFile", "/tmp/Root+CA.pem"],
        ["sslCA=%2Ftmp%2FLegacy.pem&TLS%43AFile=%2Ftmp%2FRootCA.pem", "tlsCAFile", "/tmp/RootCA.pem"],
        ["tlsCertificateKeyFile=%2Ftmp%2FClient.pem", "tlsCertificateKeyFile", "/tmp/Client.pem"],
        ["tlsCertificateKeyFilePassword=Fixture%2BPass", "passphrase", "Fixture+Pass"],
        ["SSL%50ass=Fixture%2BPass%26Case", "passphrase", "Fixture+Pass&Case"],
        ["sslPass=Legacy&tlsCertificateKeyFilePassword=Modern", "passphrase", "Modern"],
      ]) {
        for (const uri of [base, srv]) {
          for (const tlsAliases of ["", "&ssl=true&tls=true", "&ssl=false", "&tls=false", "&SSL=%46aLsE&t%6Cs=false", "&ssl=false&tls=false&tls=false"]) {
            const options = await init(`${uri}?${query}${tlsAliases}`, undefined);
            assert.equal(options.tls, true, `${uri} ${option} should keep TLS enabled with aliases ${tlsAliases}`);
            assert.equal(options[option], expected, `${option} value should be preserved`);
          }
        }
      }
      const [, , certFile, keyFile] = process.argv;
      const splitOptions = `sslCert=${encodeURIComponent(certFile)}&sslKey=${encodeURIComponent(keyFile)}`;
      const split = await init(`${base}?${splitOptions}&ssl=false`);
      assert.equal(split.tls, true);
      assert.deepEqual(split.cert, fs.readFileSync(certFile));
      assert.deepEqual(split.key, fs.readFileSync(keyFile));
      const combined = await init(`${base}?sslCert=%2Fnonexistent&sslKey=%2Fnonexistent&tlsCertificateKeyFile=%2Ftmp%2FClient.pem`);
      assert.equal(combined.tlsCertificateKeyFile, "/tmp/Client.pem");
      assert.equal(combined.cert, undefined);
      assert.equal(combined.key, undefined);
      console.log("packaged MongoDB split credentials: TLS inferred, PEM bytes preserved, modern combined file takes precedence");
      for (const env of [undefined, "true"]) {
        await assert.rejects(init(base + "?ssl=true&tls=false", env), /All values of tls\/ssl must be the same/);
        await assert.rejects(init(base + "?ssl=true&tls=false&tls=false", env), /All values of tls\/ssl must be the same/);
        await assert.rejects(init(base + "?tls=invalid", env), { name: "MongoParseError" });
        await assert.rejects(init(base + "?ssl=true&ssl=invalid", env), /URI option "ssl" cannot appear more than once/);
        await assert.rejects(init(base + "?tls=true&tls=", env), /URI option "tls" cannot appear more than once/);
        await assert.rejects(init(base + "?" + caOption + "&SSL=true&t%6Cs=false", env),
          /All values of tls\/ssl must be the same/);
        await assert.rejects(init(base + "?" + caOption + "&ssl=false&tls=false&t%6Cs=true", env),
          /URI option "tls" cannot appear more than once/);
        await assert.rejects(init(base + "?" + caOption + "&tls=invalid", env), { name: "MongoParseError" });
        await assert.rejects(init(base + "?" + caOption + "&tls=", env), /URI option "tls" cannot be specified with no value/);
        await assert.rejects(init(base + "?tlsCAFile=", env), /cannot be specified with no value/);
        await assert.rejects(init(base + "?tlsCAFile=&tls=false", env), /cannot be specified with no value/);
      }
      console.log("packaged MongoDB TLS selection: matching aliases collapse; TLS precedence and parse errors preserved");
    } finally {
      MongoClient.connect = originalConnect;
    }
  })().catch((e) => {
    console.error(e);
    process.exitCode = 1;
  });
' "${dest}" "${mongo_tls_fixture}/Client Cert+.pem" "${mongo_tls_fixture}/Client Key+.pem"

mkdir -p "${TARGET_DIR}/usr/bin"
printf '#!/usr/bin/node\nrequire("/usr/lib/nodejs/sorry-cypress-director/packages/director/dist/index.js");\n' > "${TARGET_DIR}/usr/bin/sorry-cypress-director"
chmod 0755 "${TARGET_DIR}/usr/bin/sorry-cypress-director"
