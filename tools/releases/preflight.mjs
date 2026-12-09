import fs from 'node:fs/promises';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

export const REQUIRED_BUILD_TOOLS_VERSION = '36.0.0';
export const REQUIRED_JAVA_MAJOR = 17;
export const DEFAULT_MAX_APK_BYTES = 50 * 1024 * 1024;
export const MAX_APK_BYTES_LIMIT = 512 * 1024 * 1024;
export const MAX_BUILD_NUMBER = 2100000000;
export const MAX_VERSION_LENGTH = 40;
export const VERSION_PATTERN = /^\d+\.\d+\.\d+$/;
export const BUILD_PATTERN = /^[1-9]\d*$/;
export const COMMITTED_CHANGELOG_PATTERN = /^tools\/releases\/[a-zA-Z0-9_.-]+\.json$/;

export class PreflightError extends Error {
  constructor(message) {
    super(message);
    this.name = 'PreflightError';
  }
}

export function validateVersion(version) {
  if (typeof version !== 'string' || !VERSION_PATTERN.test(version) || version.length > MAX_VERSION_LENGTH) {
    throw new PreflightError('Invalid release version. Expected three numeric components (max 40 characters), e.g. 2.0.5.');
  }
  return version;
}

export function validateBuildNumber(build) {
  let value = build;
  if (typeof value === 'string') {
    if (!BUILD_PATTERN.test(value)) {
      throw new PreflightError('Invalid release build number. Expected an integer from 1 through 2100000000.');
    }
    value = Number(value);
  }
  if (typeof value !== 'number' || !Number.isInteger(value) || value < 1 || value > MAX_BUILD_NUMBER) {
    throw new PreflightError('Invalid release build number. Expected an integer from 1 through 2100000000.');
  }
  return value;
}

export function normalizeCertificatePin(certificate) {
  if (typeof certificate !== 'string') {
    throw new PreflightError('Invalid NOTED_SIGNING_CERT_SHA256. Expected a 64-character hex SHA-256 fingerprint.');
  }
  const normalized = certificate.replace(/:/g, '').toLowerCase();
  if (!/^[a-f0-9]{64}$/.test(normalized)) {
    throw new PreflightError('Invalid NOTED_SIGNING_CERT_SHA256. Expected a 64-character hex SHA-256 fingerprint.');
  }
  return normalized;
}

export function validateMaxBytes(maxBytes) {
  if (typeof maxBytes !== 'number' || !Number.isInteger(maxBytes) || maxBytes < 1 || maxBytes > MAX_APK_BYTES_LIMIT) {
    throw new PreflightError(`maxBytes must be an integer from 1 through ${MAX_APK_BYTES_LIMIT}.`);
  }
  return maxBytes;
}

export function parseMaxBytes(raw, defaultValue = DEFAULT_MAX_APK_BYTES) {
  if (raw === undefined) return validateMaxBytes(defaultValue);
  if (typeof raw === 'number') return validateMaxBytes(raw);
  if (typeof raw !== 'string' || !BUILD_PATTERN.test(raw)) {
    throw new PreflightError(`maxBytes must be an integer from 1 through ${MAX_APK_BYTES_LIMIT}.`);
  }
  return validateMaxBytes(Number(raw));
}

export function validateChangelog(entries) {
  if (!Array.isArray(entries) || entries.length < 1 || entries.length > 30 || entries.some(entry =>
    !entry || !['added', 'changed', 'fixed'].includes(entry.type) || typeof entry.text !== 'string' ||
    !entry.text.trim() || entry.text.length > 500 || Object.keys(entry).some(key => !['type', 'text'].includes(key)))) {
    throw new PreflightError('Changelog must contain 1–30 plain-text added, changed or fixed entries (1–500 characters).');
  }
  return entries;
}

export async function validateChangelogFile(changelogPath, { requireCommittedPath = false, cwd = process.cwd() } = {}) {
  if (typeof changelogPath !== 'string' || !changelogPath.trim()) {
    throw new PreflightError('Provide --changelog path.');
  }
  if (requireCommittedPath && !COMMITTED_CHANGELOG_PATTERN.test(changelogPath)) {
    throw new PreflightError('Use a committed changelog JSON file in tools/releases/.');
  }
  const resolved = path.resolve(cwd, changelogPath);
  let info;
  try {
    info = await fs.stat(resolved);
  } catch {
    throw new PreflightError('Changelog file is missing or unreadable.');
  }
  if (!info.isFile()) {
    throw new PreflightError('Changelog file is missing or unreadable.');
  }
  let contents;
  try {
    contents = await fs.readFile(resolved, 'utf8');
  } catch {
    throw new PreflightError('Changelog file is missing or unreadable.');
  }
  if (requireCommittedPath) {
    const committed = spawnSync('git', ['show', '--no-textconv', `HEAD:./${changelogPath}`], {
      cwd,
      encoding: 'utf8',
      windowsHide: true,
    });
    const normalizeLineEndings = text => text.replace(/\r\n/g, '\n');
    if (committed.status !== 0 ||
        normalizeLineEndings(contents) !== normalizeLineEndings(committed.stdout)) {
      throw new PreflightError('Changelog must match the version committed in HEAD.');
    }
  }
  let parsed;
  try {
    parsed = JSON.parse(contents);
  } catch {
    throw new PreflightError('Changelog file must contain valid JSON.');
  }
  return { path: changelogPath, entries: validateChangelog(parsed) };
}

export function resolveBuildToolsDir({ buildTools, env = process.env, version = REQUIRED_BUILD_TOOLS_VERSION } = {}) {
  if (typeof buildTools === 'string' && buildTools.trim()) {
    return path.resolve(buildTools);
  }
  const sdkRoot = env.ANDROID_HOME || env.ANDROID_SDK_ROOT;
  if (typeof sdkRoot === 'string' && sdkRoot.trim()) {
    return path.resolve(sdkRoot, 'build-tools', version);
  }
  throw new PreflightError(
    `Android SDK Build Tools ${version} is required. Set --build-tools or ANDROID_HOME / ANDROID_SDK_ROOT.`
  );
}

export async function verifyBuildTools(buildToolsDir, { platform = process.platform } = {}) {
  if (typeof buildToolsDir !== 'string' || !buildToolsDir.trim()) {
    throw new PreflightError(`Android SDK Build Tools ${REQUIRED_BUILD_TOOLS_VERSION} directory is required.`);
  }
  const resolvedDir = path.resolve(buildToolsDir);
  const aaptPath = path.join(resolvedDir, platform === 'win32' ? 'aapt.exe' : 'aapt');
  const apksignerJarPath = path.join(resolvedDir, 'lib', 'apksigner.jar');
  for (const toolPath of [aaptPath, apksignerJarPath]) {
    let info;
    try {
      info = await fs.stat(toolPath);
    } catch {
      throw new PreflightError(`Android SDK Build Tools ${REQUIRED_BUILD_TOOLS_VERSION} is incomplete: missing aapt or lib/apksigner.jar.`);
    }
    if (!info.isFile()) {
      throw new PreflightError(`Android SDK Build Tools ${REQUIRED_BUILD_TOOLS_VERSION} is incomplete: missing aapt or lib/apksigner.jar.`);
    }
  }
  const properties = await fs.readFile(path.join(resolvedDir, 'source.properties'), 'utf8').catch(() => '');
  const revision = properties.match(/^[ \t]*Pkg\.Revision[ \t]*=[ \t]*(\S+)[ \t]*\r?$/m)?.[1];
  if (revision !== REQUIRED_BUILD_TOOLS_VERSION) {
    throw new PreflightError(`Android SDK Build Tools ${REQUIRED_BUILD_TOOLS_VERSION} is required. Check Pkg.Revision in source.properties.`);
  }
  return { buildToolsDir: resolvedDir, aaptPath, apksignerJarPath };
}

export function resolveJavaExecutable({ env = process.env, platform = process.platform } = {}) {
  const javaHome = env.JAVA_HOME;
  if (typeof javaHome === 'string' && javaHome.trim()) {
    return path.join(path.resolve(javaHome), 'bin', platform === 'win32' ? 'java.exe' : 'java');
  }
  return 'java';
}

export function parseJavaMajorVersion(output) {
  const match = String(output ?? '').match(/version\s+"(\d+)(?:\.(\d+))?/i);
  if (!match) return null;
  const first = Number(match[1]);
  if (first === 1 && match[2]) return Number(match[2]);
  return Number.isInteger(first) ? first : null;
}

function defaultRunVersionProbe(executable, args) {
  return spawnSync(executable, args, { encoding: 'utf8', windowsHide: true, shell: false, maxBuffer: 1024 * 1024 });
}

export async function verifyJavaToolchain({
  requiredMajor = REQUIRED_JAVA_MAJOR,
  env = process.env,
  platform = process.platform,
  probe = defaultRunVersionProbe,
} = {}) {
  const javaPath = resolveJavaExecutable({ env, platform });
  const result = probe(javaPath, ['-version']);
  if (!result || result.error || result.status !== 0) {
    throw new PreflightError(`Java ${requiredMajor} is required for Android beta builds and APK signature verification.`);
  }
  const combined = `${result.stderr ?? ''}\n${result.stdout ?? ''}`;
  const major = parseJavaMajorVersion(combined);
  if (major !== requiredMajor) {
    throw new PreflightError(`Java ${requiredMajor} is required for Android beta builds and APK signature verification.`);
  }
  return { javaPath, javaMajor: major };
}

/**
 * Read-only preflight shared by local release preparation and CI.
 * Never reads Supabase credentials or keystore secrets and performs no writes or network calls.
 */
export async function runPreflight({
  version,
  build,
  changelog,
  requireCommittedChangelog = false,
  buildTools,
  certificate,
  maxBytes = DEFAULT_MAX_APK_BYTES,
  cwd = process.cwd(),
  env = process.env,
  platform = process.platform,
  javaProbe = defaultRunVersionProbe,
} = {}) {
  const validVersion = validateVersion(version);
  const validBuild = validateBuildNumber(build);
  normalizeCertificatePin(certificate);
  const validMaxBytes = parseMaxBytes(maxBytes);

  let changelogEntries = null;
  if (changelog !== undefined) {
    const validatedChangelog = await validateChangelogFile(changelog, {
      requireCommittedPath: requireCommittedChangelog,
      cwd,
    });
    changelogEntries = validatedChangelog.entries.length;
  } else if (requireCommittedChangelog) {
    throw new PreflightError('Provide --changelog path.');
  }

  const resolvedBuildToolsDir = resolveBuildToolsDir({ buildTools, env });
  const tools = await verifyBuildTools(resolvedBuildToolsDir, { platform });
  const java = await verifyJavaToolchain({ env, platform, probe: javaProbe });

  const summary = {
    version: validVersion,
    build_number: validBuild,
    channel: 'beta',
    max_bytes: validMaxBytes,
    build_tools: tools.buildToolsDir,
    java_major: java.javaMajor,
  };
  if (changelogEntries !== null) {
    summary.changelog_entries = changelogEntries;
  }
  return summary;
}
