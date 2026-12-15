// Checks that postman-collection's dynamic variables load and run on the
// faker major pinned by this package (faker 10.5.0, via
// patch/postman-collection-faker-v5.patch). Every $random* generator must
// return a value, the resolved @faker-js/faker must be at least 10.5.0, the
// output format of each variable must match what faker v5 produced (or the
// documented intentional change), and loading or running the generators must
// not print faker deprecation output.
//
// Usage: node postman-collection-faker-check.js <package-root>
const path = require('path');

const root = path.resolve(process.argv[2] || '.');
// postman-collection is a transitive dependency (newman pins it), so resolve it
// from newman's own directory; pnpm's strict layout does not expose it at root.
const newmanRoot = path.dirname(require.resolve('newman/package.json', { paths: [root] }));
const pcRoot = path.dirname(require.resolve('postman-collection/package.json', { paths: [newmanRoot] }));
const fakerPkg = require(require.resolve('@faker-js/faker/package.json', { paths: [pcRoot] }));

const failures = [];
const [major, minor, patch] = fakerPkg.version.split('.').map(Number);
if (major < 10 || (major === 10 && (minor < 5 || (minor === 5 && patch < 0)))) {
  failures.push('resolved @faker-js/faker is ' + fakerPkg.version + ', expected 10.5.0 or later');
}

// Output format per variable, matching faker v5 output (see the README entry
// for the intentional changes: $randomAvatarImage and $randomImageDataUri).
const CATEGORIES = ['abstract', 'animals', 'business', 'cats', 'city', 'food', 'nightlife',
  'fashion', 'people', 'nature', 'sports', 'transport'];
const formats = {
  $randomCreditCardMask: /^\d{4}$/,
  $randomPhoneNumber: /^[2-9]\d{2}-[2-9]\d{2}-\d{4}$/,
  $randomPhoneNumberExt: /^[1-9]\d?-[2-9]\d{2}-[2-9]\d{2}-\d{4}$/,
  $randomBitcoin: /^[13][1-9A-HJ-NP-Za-km-z]{24,33}$/,
  $randomLatitude: /^-?\d+\.\d{4}$/,
  $randomLongitude: /^-?\d+\.\d{4}$/,
  $randomImageUrl: /^http:\/\/placeimg\.com\/640\/480$/,
  $randomUrl: /^https?:\/\/[^/\s]+$/,
  // faker 10 picks among its own avatar hosts, so only the https URL shape is fixed.
  $randomAvatarImage: /^https:\/\/[^\s/]+\/\S+$/,
  $randomImageDataUri: /^data:image\/svg\+xml;charset=UTF-8,/,
  $randomHexColor: /^#[0-9a-f]{6}$/,
  $randomBoolean: /^(true|false)$/,
  $randomAlphaNumeric: /^[0-9a-z]$/,
  $randomSemver: /^\d\.\d\.\d$/,
};
for (const category of CATEGORIES) {
  const name = '$random' + category[0].toUpperCase() + category.slice(1) + 'Image';
  formats[name] = new RegExp('^http://placeimg\\.com/640/480/' + category + '$');
}

const warnings = [];
const origWarn = console.warn;
const origError = console.error;
console.warn = function () { warnings.push(Array.from(arguments).join(' ')); };
console.error = function () { warnings.push(Array.from(arguments).join(' ')); };

let dynamicVariables;
try {
  dynamicVariables = require(path.join(pcRoot, 'lib/superstring/dynamic-variables.js'));
} catch (err) {
  console.warn = origWarn;
  console.error = origError;
  console.error('postman-collection dynamic variables failed to load:', err.message);
  process.exit(1);
}

const names = Object.keys(dynamicVariables);
const values = {};
for (const name of names) {
  let value;
  try {
    value = dynamicVariables[name].generator();
  } catch (err) {
    failures.push(name + ' threw: ' + err.message);
    continue;
  }
  if (typeof value === 'function') {
    failures.push(name + ' returned a function');
    continue;
  }
  const text = value === null || value === undefined ? '' : String(value);
  if (text === '' || text === 'undefined' || text === 'null' || text === '[object Object]') {
    failures.push(name + ' returned an empty or non-value: ' + JSON.stringify(text));
    continue;
  }
  values[name] = text;
}

// Exercise interpolation with fixed Faker outputs so these regressions cannot
// pass by chance.
const { Property } = require(path.join(pcRoot, 'lib/collection/property.js'));
const { faker } = require(require.resolve('@faker-js/faker', { paths: [pcRoot] }));
const { latitude, longitude } = faker.location;
const { alphanumeric } = faker.string;
const { paragraph } = faker.lorem;
const { int } = faker.number;
const { arrayElement } = faker.helpers;
function checkInterpolation(name, expected) {
  const actual = Property.replaceSubstitutions('{{' + name + '}}');
  if (actual !== expected) {
    failures.push(name + ' interpolated as ' + JSON.stringify(actual) + ', expected ' + JSON.stringify(expected));
  }
}
try {
  faker.location.latitude = () => 12.34;
  faker.location.longitude = () => -56.78;
  faker.string.alphanumeric = (options) => options?.casing === 'lower' ? 'a' : 'A';
  faker.lorem.paragraph = () => 'A paragraph.';
  const interpolated = {
    $randomLatitude: '12.3400',
    $randomLongitude: '-56.7800',
    $randomAlphaNumeric: 'a',
    $randomLoremParagraphs: 'A paragraph.\n \rA paragraph.\n \rA paragraph.',
  };
  for (const [name, expected] of Object.entries(interpolated)) {
    checkInterpolation(name, expected);
  }

  // Force both ends of each range. The lower endpoint also distinguishes
  // the constrained leading phone digits (2) from the ordinary digits (0).
  for (const [index, bitcoin, phone, extension, semver] of [
    [0, '1' + '1'.repeat(24), '200-200-0000', 1, '0.0.0'],
    [-1, '3' + 'Z'.repeat(33), '999-999-9999', 99, '9.9.9'],
  ]) {
    faker.helpers.arrayElement = (items) => items.at(index);
    faker.number.int = (options = {}) => {
      const { min = 0, max = 9 } = typeof options === 'number' ? { max: options } : options;
      return index === 0 ? min : max;
    };
    checkInterpolation('$randomBitcoin', bitcoin);
    checkInterpolation('$randomPhoneNumber', phone);
    checkInterpolation('$randomPhoneNumberExt', extension + '-' + phone);
    checkInterpolation('$randomSemver', semver);
  }
} finally {
  faker.location.latitude = latitude;
  faker.location.longitude = longitude;
  faker.string.alphanumeric = alphanumeric;
  faker.lorem.paragraph = paragraph;
  faker.number.int = int;
  faker.helpers.arrayElement = arrayElement;
}

console.warn = origWarn;
console.error = origError;

// Format assertions: every generator named in `formats` must exist and must
// match its expected shape. A value that drifts (for example a masked card
// number or a different image host) fails the build.
for (const name of Object.keys(formats)) {
  if (!(name in values)) {
    failures.push(name + ' is missing from dynamic variables');
    continue;
  }
  if (!formats[name].test(values[name])) {
    failures.push(name + ' returned ' + JSON.stringify(values[name]) + ', expected format ' + formats[name]);
  }
}

// The image data URI must carry the 640x480 dimensions it names.
if (values.$randomImageDataUri) {
  const svg = decodeURIComponent(values.$randomImageDataUri);
  if (svg.indexOf('width="640" height="480"') === -1) {
    failures.push('$randomImageDataUri does not carry width="640" height="480"');
  }
}

if (warnings.length) {
  failures.push('faker printed ' + warnings.length + ' warning(s), first: ' + warnings[0]);
}

console.log('dynamic variables:', names.length, '@faker-js/faker:', fakerPkg.version);
if (failures.length) {
  console.error('postman-collection faker check FAILED');
  for (const f of failures) console.error(' -', f);
  process.exit(1);
}
console.log('postman-collection faker check passed (' + Object.keys(formats).length + ' format assertions)');
