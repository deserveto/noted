import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  PreflightError,
  REQUIRED_BUILD_TOOLS_VERSION,
  parseJavaMajorVersion,
  parseMaxBytes,
  resolveBuildToolsDir,
  resolveJavaExecutable,
  runPreflight,
  validateBuildNumber,
  validateChangelogFile,
  validateVersion,
  verifyBuildTools,
  verifyJavaToolchain,
} from '../../tools/releases/preflight.mjs';
import { inspectApk, parseArgs } from '../../tools/releases/release.mjs';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const releaseCli = path.join(repoRoot, 'tools', 'releases', 'release.mjs');
const validCert = 'ab'.repeat(32);
const colonCert = validCert.toUpperCase().match(/.{2}/g).join(':');
const validChangelog = [{ type: 'fixed', text: 'Verify beta preflight checks offline.' }];

async function createFakeBuildTools(rootDir, {
  platform = process.platform,
  includeAapt = true,
  includeApksigner = true,
  revision = REQUIRED_BUILD_TOOLS_VERSION,
} = {}) {
  const buildToolsDir = path.join(rootDir, 'build-tools', REQUIRED_BUILD_TOOLS_VERSION);
  await fs.mkdir(path.join(buildToolsDir, 'lib'), { recursive: true });
  if (includeAapt) {
    await fs.writeFile(path.join(buildToolsDir, platform === 'win32' ? 'aapt.exe' : 'aapt'), 'stub-aapt');
  }
  if (includeApksigner) {
    await fs.writeFile(path.join(buildToolsDir, 'lib', 'apksigner.jar'), 'stub-apksigner');
  }
  await fs.writeFile(path.join(buildToolsDir, 'source.properties'), `Pkg.Revision=${revision}
`);
  return buildToolsDir;
}

function gitIn(cwd, args) {
  const result = spawnSync('git', args, { cwd, encoding: 'utf8', windowsHide: true });
  assert.equal(result.status, 0, result.stderr || result.error?.message);
  return result.stdout;
}

function fakeJavaProbe(stderr, status = 0, error = null) {
  return (_exe, args) => {
    assert.deepEqual(args, ['-version']);
    return { status, error, stdout: '', stderr };
  };
}

test('runPreflight succeeds offline with valid fixtures and zero Supabase credentials', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-preflight-ok-'));
  try {
    const buildToolsDir = await createFakeBuildTools(tempRoot);
    const changelogDir = path.join(tempRoot, 'tools', 'releases');
    await fs.mkdir(changelogDir, { recursive: true });
    await fs.writeFile(path.join(changelogDir, '2.0.5-build-8.json'), JSON.stringify(validChangelog));
    gitIn(tempRoot, ['init', '-q']);
    gitIn(tempRoot, ['add', '--', 'tools/releases/2.0.5-build-8.json']);
    gitIn(tempRoot, ['-c', 'user.name=Noted fixture', '-c', 'user.email=fixture@example.invalid',
      '-c', 'commit.gpgsign=false', 'commit', '-qm', 'Release fixture']);

    const summary = await runPreflight({
      version: '2.0.5',
      build: '8',
      changelog: 'tools/releases/2.0.5-build-8.json',
      requireCommittedChangelog: true,
      certificate: colonCert,
      maxBytes: '52428800',
      cwd: tempRoot,
      env: { ANDROID_HOME: tempRoot, JAVA_HOME: path.join(tempRoot, 'jdk-17') },
      javaProbe: fakeJavaProbe('openjdk version "17.0.12" 2024-07-16'),
    });

    assert.deepEqual(summary, {
      version: '2.0.5',
      build_number: 8,
      channel: 'beta',
      max_bytes: 52428800,
      build_tools: buildToolsDir,
      java_major: 17,
      changelog_entries: 1,
    });
    assert.equal(JSON.stringify(summary).includes(validCert), false);
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('runPreflight resolves ANDROID_SDK_ROOT when ANDROID_HOME is absent and allows omitting changelog locally', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-preflight-sdkroot-'));
  try {
    const buildToolsDir = await createFakeBuildTools(tempRoot);
    const summary = await runPreflight({
      version: '2.0.6',
      build: 9,
      certificate: validCert,
      env: { ANDROID_SDK_ROOT: tempRoot },
      javaProbe: fakeJavaProbe('java version "17.0.1"'),
    });
    assert.equal(summary.build_tools, buildToolsDir);
    assert.equal(summary.java_major, 17);
    assert.equal('changelog_entries' in summary, false);
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('build-tools and Java toolchain resolution rejects missing SDK tools and wrong Java versions', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-preflight-tools-'));
  try {
    assert.throws(() => resolveBuildToolsDir({ env: {} }), PreflightError);

    const missingAaptDir = await createFakeBuildTools(path.join(tempRoot, 'no-aapt'), { includeAapt: false });
    await assert.rejects(verifyBuildTools(missingAaptDir), PreflightError);

    const missingJarDir = await createFakeBuildTools(path.join(tempRoot, 'no-jar'), { includeApksigner: false });
    await assert.rejects(verifyBuildTools(missingJarDir), PreflightError);

    await assert.rejects(verifyBuildTools(path.join(tempRoot, 'does-not-exist')), PreflightError);

    const explicitWrongVersion = await createFakeBuildTools(path.join(tempRoot, 'wrong-version'), {
      revision: '37.0.0',
    });
    await assert.rejects(
      verifyBuildTools(resolveBuildToolsDir({ buildTools: explicitWrongVersion })),
      /Check Pkg.Revision/
    );

    assert.equal(parseJavaMajorVersion('openjdk version "17.0.12" 2024-07-16'), 17);
    assert.equal(parseJavaMajorVersion('openjdk version "17-ea"'), 17);
    assert.equal(parseJavaMajorVersion('java version "1.8.0_402"'), 8);
    assert.equal(parseJavaMajorVersion('openjdk version "21.0.4"'), 21);
    assert.equal(parseJavaMajorVersion('not a java banner'), null);

    assert.equal(resolveJavaExecutable({ env: {}, platform: 'linux' }), 'java');
    assert.equal(
      resolveJavaExecutable({ env: { JAVA_HOME: '/opt/jdk-17' }, platform: 'linux' }),
      path.join(path.resolve('/opt/jdk-17'), 'bin', 'java')
    );

    await assert.rejects(
      verifyJavaToolchain({ env: {}, probe: fakeJavaProbe('', null, new Error('ENOENT')) }),
      /Java 17/
    );
    await assert.rejects(
      verifyJavaToolchain({ env: {}, probe: fakeJavaProbe('openjdk version "21.0.4"') }),
      /Java 17/
    );
    await assert.rejects(
      verifyJavaToolchain({ env: {}, probe: fakeJavaProbe('java version "1.8.0_402"') }),
      /Java 17/
    );
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('preflight rejects invalid release identity, certificate pin, size limit, and changelog inputs', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-preflight-invalid-'));
  try {
    const buildToolsDir = await createFakeBuildTools(tempRoot);
    const validBase = {
      version: '2.0.5',
      build: '8',
      buildTools: buildToolsDir,
      certificate: validCert,
      env: {},
      javaProbe: fakeJavaProbe('openjdk version "17.0.12"'),
    };

    for (const badVersion of ['', '2.0', '2.0.1-beta', 'v2.0.1', '1.2.3.4', `${'1'.repeat(37)}.0.0`, undefined]) {
      assert.throws(() => validateVersion(badVersion), PreflightError);
      await assert.rejects(runPreflight({ ...validBase, version: badVersion }), PreflightError);
    }

    for (const badBuild of ['', '0', '-1', '1.5', 'abc', '2100000001', 0, -2, 2100000001, undefined]) {
      assert.throws(() => validateBuildNumber(badBuild), PreflightError);
      await assert.rejects(runPreflight({ ...validBase, build: badBuild }), PreflightError);
    }

    for (const badCert of ['', 'ab'.repeat(31), 'zz'.repeat(32), undefined]) {
      await assert.rejects(runPreflight({ ...validBase, certificate: badCert }), /NOTED_SIGNING_CERT_SHA256/);
    }

    for (const badMax of ['', '0', '-1', '50mb', '1.5', '536870913', null]) {
      assert.throws(() => parseMaxBytes(badMax), /maxBytes/);
      await assert.rejects(runPreflight({ ...validBase, maxBytes: badMax }), /maxBytes/);
    }

    await assert.rejects(
      runPreflight({ ...validBase, requireCommittedChangelog: true }),
      /changelog/i
    );
    await assert.rejects(
      validateChangelogFile('../outside.json', { requireCommittedPath: true, cwd: tempRoot }),
      /tools\/releases/
    );
    await assert.rejects(
      validateChangelogFile('tools/releases/missing.json', { requireCommittedPath: true, cwd: tempRoot }),
      /missing/i
    );

    const badJsonPath = path.join(tempRoot, 'bad.json');
    await fs.writeFile(badJsonPath, '{not json');
    await assert.rejects(validateChangelogFile(badJsonPath), /valid JSON/);

    const extraKeyPath = path.join(tempRoot, 'extra-key.json');
    await fs.writeFile(extraKeyPath, JSON.stringify([{ type: 'fixed', text: 'ok', extra: true }]));
    await assert.rejects(validateChangelogFile(extraKeyPath), /Changelog/);

    const tooManyPath = path.join(tempRoot, 'too-many.json');
    await fs.writeFile(tooManyPath, JSON.stringify(Array.from({ length: 31 }, () => ({ type: 'fixed', text: 'x' }))));
    await assert.rejects(validateChangelogFile(tooManyPath), /Changelog/);
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('inspectApk fails fast on missing build tools before creating snapshots when using real runner', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-inspect-missing-tools-'));
  try {
    const apkPath = path.join(tempRoot, 'sample.apk');
    await fs.writeFile(apkPath, Buffer.from('dummy apk bytes'));
    await assert.rejects(
      inspectApk({
        apk: apkPath,
        version: '2.0.5',
        build: 8,
        buildTools: tempRoot,
        certificate: validCert,
      }),
      PreflightError
    );
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('parseArgs enforces strict flag allowlist and supports preflight boolean flag', () => {
  const parsed = parseArgs([
    'preflight',
    '--version', '2.0.5',
    '--build', '8',
    '--changelog', 'tools/releases/2.0.5-build-8.json',
    '--require-committed-changelog',
  ]);
  assert.equal(parsed.command, 'preflight');
  assert.equal(parsed.values['require-committed-changelog'], true);
  assert.equal(parsed.values.version, '2.0.5');

  assert.throws(() => parseArgs(['preflight', '--service-key', 'secret']), PreflightError);
  assert.throws(() => parseArgs(['preflight', '--version', '2.0.5', '--version', '2.0.6']), PreflightError);
  assert.throws(() => parseArgs(['unknown', '--version', '2.0.5']), PreflightError);
});

test('CLI preflight runs offline without Supabase credentials and fails cleanly on missing tools or bad identity', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-cli-preflight-'));
  try {
    const cleanEnv = {
      PATH: process.env.PATH ?? '',
      SystemRoot: process.env.SystemRoot ?? '',
      TEMP: process.env.TEMP ?? os.tmpdir(),
      TMP: process.env.TMP ?? os.tmpdir(),
      NOTED_SIGNING_CERT_SHA256: validCert,
      ANDROID_HOME: tempRoot,
    };

    const missingTools = spawnSync(
      process.execPath,
      [releaseCli, 'preflight', '--version', '2.0.5', '--build', '8'],
      { cwd: repoRoot, env: cleanEnv, encoding: 'utf8', windowsHide: true }
    );
    assert.equal(missingTools.status, 1);
    assert.match(missingTools.stderr, /Build Tools 36\.0\.0/);
    assert.equal(missingTools.stderr.includes(validCert), false);

    await createFakeBuildTools(tempRoot);
    const missingJava = spawnSync(
      process.execPath,
      [releaseCli, 'preflight', '--version', '2.0.5', '--build', '8'],
      {
        cwd: repoRoot,
        env: { ...cleanEnv, JAVA_HOME: path.join(tempRoot, 'missing-jdk') },
        encoding: 'utf8',
        windowsHide: true,
      }
    );
    assert.equal(missingJava.status, 1);
    assert.match(missingJava.stderr, /Java 17/);

    const badIdentity = spawnSync(
      process.execPath,
      [releaseCli, 'preflight', '--version', 'bad', '--build', '8'],
      { cwd: repoRoot, env: cleanEnv, encoding: 'utf8', windowsHide: true }
    );
    assert.equal(badIdentity.status, 1);
    assert.match(badIdentity.stderr, /Invalid release version/);
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('committed changelog validation rejects untracked and edited changelogs', async () => {
  const tempRoot = await fs.mkdtemp(path.join(os.tmpdir(), 'noted-changelog-git-'));
  try {
    const changelog = 'tools/releases/release.json';
    await fs.mkdir(path.join(tempRoot, 'tools', 'releases'), { recursive: true });
    await fs.writeFile(path.join(tempRoot, changelog), JSON.stringify(validChangelog));
    const verify = () => validateChangelogFile(changelog, {
      requireCommittedPath: true,
      cwd: tempRoot,
    });

    gitIn(tempRoot, ['init', '-q']);
    await assert.rejects(verify(), /committed in HEAD/);
    gitIn(tempRoot, ['add', '--', changelog]);
    await assert.rejects(verify(), /committed in HEAD/);
    gitIn(tempRoot, ['-c', 'user.name=Noted fixture', '-c', 'user.email=fixture@example.invalid',
      '-c', 'commit.gpgsign=false', 'commit', '-qm', 'Release fixture']);
    assert.deepEqual((await verify()).entries, validChangelog);

    await fs.writeFile(path.join(tempRoot, changelog), JSON.stringify([
      { type: 'fixed', text: 'Different changelog content.' },
    ]));
    await assert.rejects(verify(), /committed in HEAD/);
  } finally {
    await fs.rm(tempRoot, { recursive: true, force: true });
  }
});

test('all committed release changelogs under tools/releases/ satisfy the schema', async () => {
  const jsonFiles = gitIn(repoRoot, ['ls-tree', '-r', '--name-only', 'HEAD', '--', 'tools/releases/'])
    .trim().split(/\r?\n/).filter(name => name.endsWith('.json'));
  assert.ok(jsonFiles.length > 0);
  for (const name of jsonFiles) {
    const result = await validateChangelogFile(name, {
      requireCommittedPath: true,
      cwd: repoRoot,
    });
    assert.ok(result.entries.length >= 1);
  }
});
