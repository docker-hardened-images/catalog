// Checks that newman's CSV iteration-data loader works with the csv-parse
// major pinned by this package (csv-parse 7, via patch/newman-csv-parse.patch).
// Runs newman's real run path against a local HTTP server and asserts the
// parsed values, so a missing or wrong adapter fails the build.
//
// Usage: node newman-csv-check.js <package-root>
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');

const root = path.resolve(process.argv[2] || '.');
const newman = require(require.resolve('newman', { paths: [root] }));

const csv = [
  'name,count,flag',
  'alice,3,"quoted"',
  'bob,4.5,x',
  '"carol, jr",7,y',
  'dave,5,The 5" model',
  '',
].join('\n');

const expected = [
  { name: 'alice', count: 3, flag: 'quoted' },
  { name: 'bob', count: 4.5, flag: 'x' },
  { name: 'carol, jr', count: 7, flag: 'y' },
  { name: 'dave', count: 5, flag: 'The 5" model' },
];

const server = http.createServer((req, res) => {
  res.writeHead(200, { 'content-type': 'text/plain' });
  res.end('ok');
});

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'newman-csv-'));
const dataFile = path.join(dir, 'data.csv');
fs.writeFileSync(dataFile, csv);

const collection = {
  info: {
    name: 'csv iteration check',
    schema: 'https://schema.getpostman.com/json/collection/v2.1.0/collection.json',
  },
  item: [
    {
      name: 'row',
      request: { url: 'http://127.0.0.1:PORT/', method: 'GET' },
      event: [
        {
          listen: 'test',
          script: {
            type: 'text/javascript',
            exec: [
              'pm.test("ROW " + JSON.stringify({',
              '  name: pm.iterationData.get("name"),',
              '  count: pm.iterationData.get("count"),',
              '  flag: pm.iterationData.get("flag")',
              '}), function () {});',
            ],
          },
        },
      ],
    },
  ],
};

server.listen(0, '127.0.0.1', () => {
  const port = server.address().port;
  collection.item[0].request.url = `http://127.0.0.1:${port}/`;

  newman.run(
    { collection, iterationData: dataFile, reporters: [], delayRequest: 0, timeout: 10000 },
    (err, summary) => {
      server.close();
      fs.rmSync(dir, { recursive: true, force: true });
      if (err) {
        console.error('newman run failed:', err.message);
        process.exit(1);
      }

      const rows = [];
      for (const exec of summary.run.executions) {
        for (const a of exec.assertions || []) {
          if (a.assertion.startsWith('ROW ')) rows.push(JSON.parse(a.assertion.slice(4)));
        }
      }

      const failed = summary.run.failures.length;
      const same = JSON.stringify(rows) === JSON.stringify(expected);
      console.log('iterations:', summary.run.stats.iterations.total, 'failures:', failed);
      console.log('rows:', JSON.stringify(rows));
      if (failed !== 0 || !same || rows.length !== expected.length) {
        console.error('newman CSV iteration check FAILED');
        console.error('expected:', JSON.stringify(expected));
        process.exit(1);
      }
      console.log('newman CSV iteration check passed');
    },
  );
});
