import '@angular/compiler';
import assert from 'node:assert/strict';
import {PlatformLocation} from '@angular/common';
import {
  HttpBackend,
  HttpClient,
  HttpResponse,
  HttpXsrfTokenExtractor,
  provideHttpClient,
  withXsrfConfiguration,
  ɵREQUESTS_CONTRIBUTE_TO_STABILITY,
} from '@angular/common/http';
import {createEnvironmentInjector, PLATFORM_ID, ɵPendingTasksInternal} from '@angular/core';
import {firstValueFrom, of} from 'rxjs';

// Exercise the installed HttpClient and interceptor without issuing network requests.
const origin = 'https://jupyter.example';
const page = `${origin}/dashboard/`;
const token = 'fixture-xsrf-token';
const headerName = 'X-XSRF-TOKEN';
let request;
let tokenReads = 0;
const injector = createEnvironmentInjector([
  provideHttpClient(withXsrfConfiguration({headerName})),
  {provide: PLATFORM_ID, useValue: 'browser'},
  {provide: PlatformLocation, useValue: {href: page}},
  {
    provide: HttpXsrfTokenExtractor,
    useValue: {
      getToken() {
        tokenReads++;
        return token;
      },
    },
  },
  {provide: ɵPendingTasksInternal, useValue: {}},
  {provide: ɵREQUESTS_CONTRIBUTE_TO_STABILITY, useValue: false},
  {
    provide: HttpBackend,
    useValue: {
      handle(req) {
        request = req;
        return of(new HttpResponse({status: 200}));
      },
    },
  },
], null);

async function assertRequest(client, method, url, expected, label = `${method} ${url}`) {
  request = undefined;
  tokenReads = 0;
  await firstValueFrom(client.request(method, url));
  assert.equal(request?.url, url, `${label} must reach the in-memory backend unchanged`);
  assert.equal(request.headers.get(headerName), expected, label);
  assert.equal(tokenReads, expected === null ? 0 : 1, `${label}: token reads`);
}

async function assertParserOutcomes(client) {
  // Keep the request text identical while varying what the platform parser
  // reports. This tests that the original reference reaches the parser and
  // that the interceptor trusts its origin decision, not the URL spelling.
  const reference = '../api/./notebooks';
  const NativeURL = globalThis.URL;
  for (const [label, resolved, expected] of [
    ['same origin', `${origin}/api/notebooks`, token],
    ['different origin', 'https://other.example/api/notebooks', null],
    ['parse error', null, null],
  ]) {
    const calls = [];
    globalThis.URL = new Proxy(NativeURL, {
      construct(target, args, newTarget) {
        calls.push(args);
        if (args[0] !== reference) return Reflect.construct(target, args, newTarget);
        if (resolved === null) throw new TypeError('Fixture URL parse error');
        return new NativeURL(resolved);
      },
    });
    try {
      await assertRequest(client, 'POST', reference, expected, label);
      assert.deepEqual(calls, [[page], [reference, origin]], `${label}: parse the page URL and original request URL`);
    } finally {
      globalThis.URL = NativeURL;
    }
  }
}

try {
  const client = injector.get(HttpClient);
  for (const [method, url, expected] of [
    ['POST', '/api/notebooks', token],
    ['POST', '../api/./notebooks', token],
    ['POST', `${origin}/api/notebooks`, token],
    ['POST', 'https://JUPYTER.example:443/api/notebooks', token],
    ['POST', 'https://other.example/api/notebooks', null],
    ['POST', 'https://OTHER.example:443/api/notebooks', null],
    ['POST', 'https://jupyter.example:8443/api/notebooks', null],
    ['POST', 'http://jupyter.example/api/notebooks', null],
    ['GET', '/api/notebooks', null],
    ['HEAD', '/api/notebooks', null],
  ]) {
    await assertRequest(client, method, url, expected);
  }
  await assertParserOutcomes(client);
  console.log('XSRF URL parser outcomes passed: same origin, different origin, parse error');
} finally {
  injector.destroy();
}
console.log('XSRF origin checks passed');
