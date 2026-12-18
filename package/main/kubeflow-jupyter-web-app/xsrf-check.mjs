// Checks the XSRF backport (patch/0002-angular-common-14-xsrf-same-origin.patch) in one of
// @angular/common's http bundles: build-jwa.sh runs it from the frontend directory, against
// node_modules, before `ng build`.
//
//   node xsrf-check.mjs node_modules/@angular/common/fesm2020/http.mjs
//
// HttpClient runs with HttpClientModule's interceptors against a recording backend, on a page at
// https://jwa.example/jupyter/. Mutating requests to that origin must carry X-XSRF-TOKEN; requests
// to any other origin, including the protocol-relative and backslash forms browsers normalize to
// one, must not. The 14.3.0 bundles fail the cross-origin cases.
import '@angular/compiler';
import { createEnvironmentInjector, importProvidersFrom } from '@angular/core';
import { PlatformLocation } from '@angular/common';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';
import { of } from 'rxjs';

const http = await import(pathToFileURL(resolve(process.argv[2])).href);
const sent = [];
const backend = {
  handle: (req) => {
    sent.push(req);
    return of(new http.HttpResponse({ status: 200 }));
  },
};
const injector = createEnvironmentInjector(
  [
    importProvidersFrom(http.HttpClientModule),
    { provide: http.HttpBackend, useValue: backend },
    { provide: http.HttpXsrfTokenExtractor, useValue: { getToken: () => 'dhi-token' } },
    { provide: PlatformLocation, useValue: { href: 'https://jwa.example/jupyter/' } },
  ],
  null,
);
const client = injector.get(http.HttpClient);
const cases = [
  ['POST', 'api/namespaces/user/notebooks', true],
  ['PATCH', '/jupyter/api/namespaces/user/notebooks/nb', true],
  ['DELETE', 'https://jwa.example/jupyter/api/namespaces/user/notebooks/nb', true],
  ['POST', '//evil.example/x', false],
  ['POST', '/\\evil.example/x', false],
  ['POST', '\\\\evil.example/x', false],
  ['POST', '\t//evil.example/x', false],
  ['PUT', 'HTTPS://evil.example/x', false],
  ['POST', 'https://jwa.example:8443/x', false],
  ['GET', 'api/namespaces', false],
];
let failed = 0;
for (const [method, url, want] of cases) {
  sent.length = 0;
  client.request(method, url, { body: {} }).subscribe();
  const got = sent.length === 1 && sent[0].headers.has('X-XSRF-TOKEN');
  console.log(`${got === want ? 'ok  ' : 'FAIL'} ${method} ${JSON.stringify(url)} token=${got}`);
  if (got !== want) failed++;
}
console.log(failed ? `${failed} case(s) failed` : 'xsrf ok');
process.exit(failed ? 1 : 0);
