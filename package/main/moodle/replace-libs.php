<?php

// Moodle executes the copies under lib/ (4.5) or public/lib/ (5.1 and 5.2).
// Replace a library only when that copy is older than the fixed release, and
// record the same version in thirdpartylibs.xml. composer.lock is rewritten
// only when it has production entries (5.2). 4.5 and 5.1 ship an empty
// production lock, so those lines keep the upstream lock. Archives are
// already in the libs directory; this script does not download them.
// firebase/php-jwt is left at the import Moodle ships. lib/lti1p3 on 5.2
// requires 6.11.1; 4.5 and 5.1 ship older imports and stay there. The fix
// for CVE-2025-45769 is a 7.x major bump.
// adodb/adodb-php is pinned to 5.22.11 (CVE-2025-46337, CVE-2025-54119)
// and tecnickcom/tcpdf to 6.10.0 (the 6.7.5 findings on 4.5). Both imports
// are marked customised in thirdpartylibs.xml; after the tarball lands,
// re-apply the removals and getTCPDFProducer edit from readme_moodle.txt.
// guzzlehttp/guzzle 7.15.2 requires guzzlehttp/psr7 ^2.13 and
// guzzlehttp/promises ^2.5.1, so psr7 is 2.13.1 (it includes the 2.12.3
// host-validation fix) and promises is 2.5.3.
//
// usage: replace-libs.php <libs-dir> <lib-root> <aws-sdk-xml-location> <slim-xml-location>
// lib-root is lib or public/lib, relative to the Moodle source root.
// The last two arguments are the thirdpartylibs.xml location names this
// line uses. Filesystem paths stay under lib-root (slim code is always
// slim/slim). 4.5 records slim as "slim"; 5.1 and 5.2 record it as
// "slim/slim". aws-sdk is "aws-sdk" on every line.

declare(strict_types=1);

$root = getcwd();
$libsDir = $argv[1] ?? '';
$libRootRel = $argv[2] ?? '';
$awsXmlLocation = $argv[3] ?? '';
$slimXmlLocation = $argv[4] ?? '';
if ($libsDir === '' || !is_dir($libsDir) || $libRootRel === '' || $awsXmlLocation === '' || $slimXmlLocation === '') {
    fwrite(STDERR, "usage: replace-libs.php <libs-dir> <lib-root> <aws-sdk-xml-location> <slim-xml-location>\n");
    exit(1);
}
$xmlMap = [
    'aws-sdk' => $awsXmlLocation,
    'slim/slim' => $slimXmlLocation,
];
$libRoot = $root . '/' . $libRootRel;
if (!is_file($root . '/composer.lock') || !is_dir($libRoot)) {
    fwrite(STDERR, "run from a moodle source root that contains composer.lock and $libRootRel\n");
    exit(1);
}

$libs = [
    [
        'composer' => 'guzzlehttp/guzzle',
        'version' => '7.15.2',
        'commit' => '744101956d78b7c1384d0cbf379db13e859167bf',
        'github' => 'guzzle/guzzle',
        'file' => 'guzzle.tar.gz',
        'archive' => 'guzzle-7.15.2',
        'lib' => 'guzzlehttp/guzzle',
        'marker' => 'CHANGELOG.md',
        'needle' => '## 7.15.2',
        'xml' => 'guzzlehttp/guzzle',
    ],
    [
        'composer' => 'guzzlehttp/promises',
        'version' => '2.5.3',
        'commit' => 'cde49999552d185d64715fe9c1f77a2aadd2f9f1',
        'github' => 'guzzle/promises',
        'file' => 'promises.tar.gz',
        'archive' => 'promises-2.5.3',
        'lib' => 'guzzlehttp/promises',
        'marker' => 'CHANGELOG.md',
        'needle' => '## 2.5.3',
        'xml' => 'guzzlehttp/promises',
    ],
    [
        'composer' => 'guzzlehttp/psr7',
        'version' => '2.13.1',
        'commit' => '95e7828100de18b4e269fb1703be530082d5166d',
        'github' => 'guzzle/psr7',
        'file' => 'psr7.tar.gz',
        'archive' => 'psr7-2.13.1',
        'lib' => 'guzzlehttp/psr7',
        'marker' => 'CHANGELOG.md',
        'needle' => '## 2.13.1',
        'xml' => 'guzzlehttp/psr7',
    ],
    [
        'composer' => 'mtdowling/jmespath.php',
        'version' => '2.9.1',
        'commit' => '9c208ba27ae7d90853c288b3795d6702eb251d34',
        'github' => 'jmespath/jmespath.php',
        'file' => 'jmespath.php.tar.gz',
        'archive' => 'jmespath.php-2.9.1',
        'lib' => 'jmespath',
        'marker' => 'CHANGELOG.md',
        'needle' => '## 2.9.1',
        'xml' => 'jmespath',
    ],
    [
        'composer' => 'aws/aws-sdk-php',
        'version' => '3.371.4',
        'commit' => '957f8a5ecc30670c95dfc37a9d04660899fc44e0',
        'github' => 'aws/aws-sdk-php',
        'file' => 'aws-sdk-php.tar.gz',
        'archive' => 'aws-sdk-php-3.371.4',
        'lib' => 'aws-sdk',
        'marker' => 'src/Sdk.php',
        'needle' => "const VERSION = '3.371.4'",
        'xml' => 'aws-sdk',
    ],
    [
        'composer' => 'slim/slim',
        'version' => '4.15.2',
        'commit' => 'e12cb05ca2a14e8f459d019e87a31dc915b80470',
        'github' => 'slimphp/Slim',
        'file' => 'slim.tar.gz',
        'archive' => 'Slim-4.15.2',
        'lib' => 'slim/slim',
        'marker' => 'CHANGELOG.md',
        'needle' => '## 4.15.2',
        'xml' => 'slim/slim',
    ],
    [
        'composer' => 'adodb/adodb-php',
        'version' => '5.22.11',
        'commit' => 'a741375176f48b084ca9a110c112323fc7101b75',
        'github' => 'ADOdb/ADOdb',
        'file' => 'adodb.tar.gz',
        'archive' => 'ADOdb-5.22.11',
        'lib' => 'adodb',
        'marker' => 'adodb.inc.php',
        'needle' => "\$ADODB_vers = 'v5.22.11",
        'xml' => 'adodb',
    ],
    [
        'composer' => 'tecnickcom/tcpdf',
        'version' => '6.10.0',
        'commit' => 'ca5b6de294512145db96bcbc94e61696599c391d',
        'github' => 'tecnickcom/TCPDF',
        'file' => 'tcpdf.tar.gz',
        'archive' => 'TCPDF-6.10.0',
        'lib' => 'tcpdf',
        'marker' => 'CHANGELOG.TXT',
        'needle' => '6.10.0 (2025-05-27)',
        'xml' => 'tcpdf',
    ],
];

foreach ($libs as $i => $lib) {
    $from = $lib['xml'];
    if (array_key_exists($from, $xmlMap)) {
        $libs[$i]['xml'] = $xmlMap[$from];
    }
}

$xmlPath = $libRoot . '/thirdpartylibs.xml';
$xmlText = file_get_contents($xmlPath);
if ($xmlText === false) {
    fwrite(STDERR, "cannot read $xmlPath\n");
    exit(1);
}
$jwtVersion = libraryVersion($xmlText, 'php-jwt');
$lockDoc = json_decode((string) file_get_contents($root . '/composer.lock'), true);
if (!is_array($lockDoc)) {
    fwrite(STDERR, "cannot parse composer.lock\n");
    exit(1);
}
$production = is_array($lockDoc['packages'] ?? null) ? $lockDoc['packages'] : [];
$jwtLock = null;
foreach ($production as $pkg) {
    if (($pkg['name'] ?? '') === 'firebase/php-jwt') {
        $jwtLock = ltrim((string) ($pkg['version'] ?? ''), 'vV');
    }
}

$tmp = sys_get_temp_dir() . '/moodle-lib-replace-' . getmypid();
if (!mkdir($tmp, 0700, true) && !is_dir($tmp)) {
    fwrite(STDERR, "cannot create $tmp\n");
    exit(1);
}

$versions = [];
$xmlVersions = [];
foreach ($libs as $lib) {
    $current = libraryVersion($xmlText, $lib['xml']);
    if (version_compare($current, $lib['version'], '==')) {
        fwrite(STDOUT, "skip {$lib['xml']} $current (already {$lib['version']})\n");
        continue;
    }
    if (version_compare($current, $lib['version'], '>')) {
        fwrite(STDERR, "{$lib['xml']} is $current, newer than pin {$lib['version']}; drop the replace-libs entry\n");
        exit(1);
    }
    fwrite(STDOUT, "replace {$lib['xml']} $current -> {$lib['version']}\n");
    $tarball = rtrim($libsDir, '/') . '/' . $lib['file'];
    if (!is_file($tarball)) {
        fwrite(STDERR, "missing archive $tarball\n");
        exit(1);
    }
    $extract = $tmp . '/' . $lib['archive'] . '-src';
    mkdir($extract);
    run(sprintf('tar -xzf %s -C %s', escapeshellarg($tarball), escapeshellarg($extract)));
    $src = $extract . '/' . $lib['archive'];
    if (!is_dir($src)) {
        fwrite(STDERR, "archive root missing: $src\n");
        exit(1);
    }
    $dest = $libRoot . '/' . $lib['lib'];
    $keepFonts = $lib['lib'] === 'tcpdf' ? listDirNames($dest . '/fonts') : [];
    $fontsReadme = null;
    if ($lib['lib'] === 'tcpdf') {
        $fontsReadmePath = $dest . '/fonts/readme_moodle.txt';
        if (is_file($fontsReadmePath)) {
            $fontsReadme = file_get_contents($fontsReadmePath);
            if ($fontsReadme === false) {
                fwrite(STDERR, "cannot read $fontsReadmePath\n");
                exit(1);
            }
        }
    }
    $restoreNestedSQL = false;
    if ($lib['lib'] === 'adodb') {
        $pdo = $dest . '/drivers/adodb-pdo.inc.php';
        $pdoText = is_file($pdo) ? (string) file_get_contents($pdo) : '';
        $restoreNestedSQL = str_contains($pdoText, 'var $_nestedSQL');
    }
    replaceTree($src, $dest);
    assertNeedle($dest . '/' . $lib['marker'], $lib['needle']);
    if ($lib['lib'] === 'adodb') {
        customiseAdodb($dest, $restoreNestedSQL);
    } elseif ($lib['lib'] === 'tcpdf') {
        customiseTcpdf($dest, $keepFonts, $fontsReadme);
    }
    $versions[$lib['composer']] = [
        'version' => $lib['version'],
        'commit' => $lib['commit'],
        'distUrl' => 'https://api.github.com/repos/' . $lib['github'] . '/zipball/' . $lib['commit'],
    ];
    $xmlVersions[$lib['xml']] = $lib['version'];
}

if ($xmlVersions !== []) {
    patchThirdPartyLibs($xmlPath, $xmlVersions);
}
if ($production === []) {
    fwrite(STDOUT, "composer.lock has no production entries; leaving it unchanged\n");
} elseif ($versions !== []) {
    patchComposerLock($root . '/composer.lock', $versions);
}

$jwtLib = $libRoot . '/php-jwt/composer.json';
if (!is_file($jwtLib)) {
    fwrite(STDERR, "php-jwt missing: $jwtLib\n");
    exit(1);
}
$xml = file_get_contents($xmlPath);
if ($xml === false || libraryVersion($xml, 'php-jwt') !== $jwtVersion) {
    fwrite(STDERR, "php-jwt thirdpartylibs.xml version changed from $jwtVersion\n");
    exit(1);
}
if ($jwtLock !== null) {
    $lock = json_decode((string) file_get_contents($root . '/composer.lock'), true);
    $still = null;
    foreach (($lock['packages'] ?? []) as $pkg) {
        if (($pkg['name'] ?? '') === 'firebase/php-jwt') {
            $still = ltrim((string) ($pkg['version'] ?? ''), 'vV');
        }
    }
    if ($still !== $jwtLock) {
        fwrite(STDERR, "php-jwt lock version changed from $jwtLock\n");
        exit(1);
    }
}

fwrite(STDOUT, "moodle libraries replaced under $libRootRel\n");
exit(0);

function libraryVersion(string $xml, string $location): string
{
    if (!preg_match_all('/<library\\b[^>]*>.*?<\\/library>/s', $xml, $blocks)) {
        fwrite(STDERR, "thirdpartylibs.xml has no library entries\n");
        exit(1);
    }
    foreach ($blocks[0] as $block) {
        if (!preg_match('/<location>' . preg_quote($location, '/') . '<\\/location>/', $block)) {
            continue;
        }
        if (!preg_match('/<version>([^<]*)<\\/version>/', $block, $m)) {
            fwrite(STDERR, "no version element for $location\n");
            exit(1);
        }
        return ltrim(trim($m[1]), 'vV');
    }
    fwrite(STDERR, "thirdpartylibs.xml has no location $location\n");
    exit(1);
}

function run(string $cmd): void
{
    passthru($cmd, $code);
    if ($code !== 0) {
        fwrite(STDERR, "command failed ($code): $cmd\n");
        exit(1);
    }
}

function replaceTree(string $src, string $dest): void
{
    if (!is_dir($dest)) {
        fwrite(STDERR, "destination missing: $dest\n");
        exit(1);
    }
    $readme = null;
    $readmePath = $dest . '/readme_moodle.txt';
    if (is_file($readmePath)) {
        $readme = file_get_contents($readmePath);
        if ($readme === false) {
            fwrite(STDERR, "cannot read $readmePath\n");
            exit(1);
        }
    }
    removeTree($dest);
    if (!mkdir($dest, 0755, true) && !is_dir($dest)) {
        fwrite(STDERR, "cannot recreate $dest\n");
        exit(1);
    }
    run(sprintf('cp -a %s/. %s/', escapeshellarg($src), escapeshellarg($dest)));
    if ($readme !== null) {
        if (file_put_contents($dest . '/readme_moodle.txt', $readme) === false) {
            fwrite(STDERR, "cannot restore readme_moodle.txt in $dest\n");
            exit(1);
        }
    }
}

function listDirNames(string $dir): array
{
    if (!is_dir($dir)) {
        return [];
    }
    $names = [];
    foreach (scandir($dir) ?: [] as $name) {
        if ($name === '.' || $name === '..') {
            continue;
        }
        $names[$name] = true;
    }
    return $names;
}

function removePath(string $path): void
{
    if (is_dir($path) && !is_link($path)) {
        removeTree($path);
        return;
    }
    if (file_exists($path) || is_link($path)) {
        unlink($path);
    }
}

// readme_moodle.txt removals for Moodle's ADOdb import.
function customiseAdodb(string $dest, bool $restoreNestedSQL): void
{
    foreach ([
        'composer.json',
        'contrib',
        'cute_icons_for_site',
        'docs',
        'nbproject',
        'pear',
        'replicate',
        'scripts',
        'server.php',
        'session',
        'tests',
    ] as $name) {
        removePath($dest . '/' . $name);
    }
    foreach (scandir($dest) ?: [] as $name) {
        if ($name === '.' || $name === '..') {
            continue;
        }
        if (str_starts_with($name, '.')) {
            removePath($dest . '/' . $name);
        }
    }
    $lang = $dest . '/lang';
    if (is_dir($lang)) {
        foreach (scandir($lang) ?: [] as $name) {
            if ($name === '.' || $name === '..' || $name === 'adodb-en.inc.php') {
                continue;
            }
            removePath($lang . '/' . $name);
        }
    }
    if (file_put_contents($dest . '/index.html', '') === false) {
        fwrite(STDERR, "cannot write $dest/index.html\n");
        exit(1);
    }
    if ($restoreNestedSQL) {
        // MDL-81555: declare $_nestedSQL on ADODB_pdo (Moodle 5.1).
        $pdo = $dest . '/drivers/adodb-pdo.inc.php';
        $text = is_file($pdo) ? file_get_contents($pdo) : false;
        if ($text === false) {
            fwrite(STDERR, "missing $pdo\n");
            exit(1);
        }
        if (!str_contains($text, 'var $_nestedSQL')) {
            $anchor = "\tvar \$_bindInputArray = true;";
            if (!str_contains($text, $anchor)) {
                fwrite(STDERR, "adodb-pdo.inc.php missing bindInputArray anchor for MDL-81555\n");
                exit(1);
            }
            $insert = $anchor . "\n\tvar \$_nestedSQL = false; // set true by the pdo_pgsql and pdo_oci drivers' _init()";
            $text = str_replace($anchor, $insert, $text, $count);
            if ($count !== 1) {
                fwrite(STDERR, "could not re-apply MDL-81555 nestedSQL patch\n");
                exit(1);
            }
            if (file_put_contents($pdo, $text) === false) {
                fwrite(STDERR, "cannot write $pdo\n");
                exit(1);
            }
        }
        if (!str_contains((string) file_get_contents($pdo), 'var $_nestedSQL')) {
            fwrite(STDERR, "MDL-81555 nestedSQL missing after customise\n");
            exit(1);
        }
    }
    if (!is_file($dest . '/readme_moodle.txt')) {
        fwrite(STDERR, "adodb readme_moodle.txt missing after customise\n");
        exit(1);
    }
}

// readme_moodle.txt steps for Moodle's TCPDF import: drop tools/examples/VERSION
// /tcpdf_import.php, keep only the fonts Moodle already shipped, and strip the
// version from getTCPDFProducer (MDL-70735).
function customiseTcpdf(string $dest, array $keepFonts, ?string $fontsReadme): void
{
    foreach (['examples', 'tools', 'VERSION', 'tcpdf_import.php'] as $name) {
        removePath($dest . '/' . $name);
    }
    $composer = $dest . '/composer.json';
    if (is_file($composer)) {
        $doc = json_decode((string) file_get_contents($composer), true);
        if (!is_array($doc)) {
            fwrite(STDERR, "cannot parse $composer\n");
            exit(1);
        }
        $changed = false;
        if (isset($doc['autoload']['classmap']) && is_array($doc['autoload']['classmap'])) {
            $filtered = [];
            foreach ($doc['autoload']['classmap'] as $entry) {
                if ($entry === 'tcpdf_import.php') {
                    $changed = true;
                    continue;
                }
                $filtered[] = $entry;
            }
            $doc['autoload']['classmap'] = $filtered;
        }
        if ($changed) {
            writeJson($composer, $doc);
        }
    }
    $fonts = $dest . '/fonts';
    if (is_dir($fonts)) {
        foreach (scandir($fonts) ?: [] as $name) {
            if ($name === '.' || $name === '..') {
                continue;
            }
            if (!isset($keepFonts[$name])) {
                removePath($fonts . '/' . $name);
            }
        }
    }
    $static = $dest . '/include/tcpdf_static.php';
    $text = is_file($static) ? file_get_contents($static) : false;
    if ($text === false) {
        fwrite(STDERR, "missing $static\n");
        exit(1);
    }
    $from = '"\x54\x43\x50\x44\x46\x20".self::getTCPDFVersion()."\x20\x28\x68\x74\x74\x70\x3a\x2f\x2f\x77\x77\x77\x2e\x74\x63\x70\x64\x66\x2e\x6f\x72\x67\x29"';
    $to = '"\x54\x43\x50\x44\x46\x20\x28\x68\x74\x74\x70\x3a\x2f\x2f\x77\x77\x77\x2e\x74\x63\x70\x64\x66\x2e\x6f\x72\x67\x29"';
    if (!str_contains($text, $from)) {
        fwrite(STDERR, "getTCPDFProducer version concat missing in $static\n");
        exit(1);
    }
    $patched = str_replace($from, $to, $text, $count);
    if ($count !== 1) {
        fwrite(STDERR, "could not strip version from getTCPDFProducer in $static\n");
        exit(1);
    }
    if (file_put_contents($static, $patched) === false) {
        fwrite(STDERR, "cannot write $static\n");
        exit(1);
    }
    $written = (string) file_get_contents($static);
    if (str_contains($written, $from)) {
        fwrite(STDERR, "getTCPDFProducer still embeds a version\n");
        exit(1);
    }
    if ($fontsReadme !== null) {
        $fontsDir = $dest . '/fonts';
        if (!is_dir($fontsDir) && !mkdir($fontsDir, 0755, true) && !is_dir($fontsDir)) {
            fwrite(STDERR, "cannot create $fontsDir\n");
            exit(1);
        }
        if (file_put_contents($fontsDir . '/readme_moodle.txt', $fontsReadme) === false) {
            fwrite(STDERR, "cannot restore fonts/readme_moodle.txt\n");
            exit(1);
        }
    }
    if (!is_file($dest . '/readme_moodle.txt')) {
        fwrite(STDERR, "tcpdf readme_moodle.txt missing after customise\n");
        exit(1);
    }
}

function removeTree(string $dir): void
{
    $it = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($dir, FilesystemIterator::SKIP_DOTS),
        RecursiveIteratorIterator::CHILD_FIRST
    );
    foreach ($it as $item) {
        if ($item->isDir()) {
            rmdir($item->getPathname());
        } else {
            unlink($item->getPathname());
        }
    }
    rmdir($dir);
}

function assertNeedle(string $path, string $needle): void
{
    $text = is_file($path) ? file_get_contents($path) : false;
    if ($text === false || !str_contains($text, $needle)) {
        fwrite(STDERR, "missing marker $needle in $path\n");
        exit(1);
    }
}

function patchThirdPartyLibs(string $path, array $versions): void
{
    $xml = file_get_contents($path);
    if ($xml === false) {
        fwrite(STDERR, "cannot read $path\n");
        exit(1);
    }
    $seen = [];
    $updated = preg_replace_callback('/<library\\b[^>]*>.*?<\\/library>/s', function (array $m) use ($versions, &$seen) {
        $block = $m[0];
        if (!preg_match('/<location>([^<]+)<\\/location>/', $block, $loc)) {
            return $block;
        }
        $location = $loc[1];
        if (!isset($versions[$location])) {
            return $block;
        }
        $count = 0;
        $block = preg_replace(
            '/<version>[^<]*<\\/version>/',
            '<version>' . $versions[$location] . '</version>',
            $block,
            1,
            $count
        );
        if ($count !== 1) {
            fwrite(STDERR, "no version element for $location\n");
            exit(1);
        }
        $seen[$location] = true;
        return $block;
    }, $xml);
    foreach ($versions as $location => $version) {
        if (empty($seen[$location])) {
            fwrite(STDERR, "thirdpartylibs.xml has no location $location\n");
            exit(1);
        }
        if (!preg_match(
            '/<location>' . preg_quote($location, '/') . '<\\/location>.*?<version>' . preg_quote($version, '/') . '<\\/version>/s',
            $updated
        )) {
            fwrite(STDERR, "thirdpartylibs.xml version for $location is not $version\n");
            exit(1);
        }
    }
    if (file_put_contents($path, $updated) === false) {
        fwrite(STDERR, "cannot write $path\n");
        exit(1);
    }
}

function patchComposerLock(string $path, array $versions): void
{
    $lock = json_decode(file_get_contents($path), true);
    if (!is_array($lock)) {
        fwrite(STDERR, "cannot parse $path\n");
        exit(1);
    }
    $found = [];
    foreach (['packages', 'packages-dev'] as $section) {
        if (!isset($lock[$section]) || !is_array($lock[$section])) {
            continue;
        }
        foreach ($lock[$section] as &$pkg) {
            $name = $pkg['name'] ?? '';
            if (!isset($versions[$name])) {
                continue;
            }
            $want = $versions[$name];
            $pkg['version'] = $want['version'];
            if (!isset($pkg['source']) || !is_array($pkg['source'])) {
                $pkg['source'] = [];
            }
            if (!isset($pkg['dist']) || !is_array($pkg['dist'])) {
                $pkg['dist'] = [];
            }
            $pkg['source']['reference'] = $want['commit'];
            $pkg['dist']['reference'] = $want['commit'];
            $pkg['dist']['url'] = $want['distUrl'];
            $found[$name] = true;
        }
        unset($pkg);
    }
    foreach ($versions as $name => $want) {
        if (empty($found[$name])) {
            fwrite(STDERR, "composer.lock missing $name\n");
            exit(1);
        }
    }
    writeJson($path, $lock);
    assertComposerLock($path, $versions);
}

function assertComposerLock(string $path, array $versions): void
{
    $lock = json_decode((string) file_get_contents($path), true);
    if (!is_array($lock)) {
        fwrite(STDERR, "cannot re-read $path\n");
        exit(1);
    }
    $checked = [];
    foreach (['packages', 'packages-dev'] as $section) {
        foreach ($lock[$section] ?? [] as $pkg) {
            $name = $pkg['name'] ?? '';
            if (!isset($versions[$name])) {
                continue;
            }
            $want = $versions[$name];
            if (($pkg['version'] ?? '') !== $want['version']) {
                fwrite(STDERR, "$name lock version is not {$want['version']}\n");
                exit(1);
            }
            if (($pkg['source']['reference'] ?? '') !== $want['commit']) {
                fwrite(STDERR, "$name source.reference is not {$want['commit']}\n");
                exit(1);
            }
            if (($pkg['dist']['reference'] ?? '') !== $want['commit']) {
                fwrite(STDERR, "$name dist.reference is not {$want['commit']}\n");
                exit(1);
            }
            if (($pkg['dist']['url'] ?? '') !== $want['distUrl']) {
                fwrite(STDERR, "$name dist.url is not {$want['distUrl']}\n");
                exit(1);
            }
            $checked[$name] = true;
        }
    }
    foreach ($versions as $name => $want) {
        if (empty($checked[$name])) {
            fwrite(STDERR, "composer.lock missing $name after rewrite\n");
            exit(1);
        }
    }
}

function writeJson(string $path, mixed $doc): void
{
    $json = json_encode($doc, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    if ($json === false) {
        fwrite(STDERR, "cannot encode $path\n");
        exit(1);
    }
    if (file_put_contents($path, $json . "\n") === false) {
        fwrite(STDERR, "cannot write $path\n");
        exit(1);
    }
}
