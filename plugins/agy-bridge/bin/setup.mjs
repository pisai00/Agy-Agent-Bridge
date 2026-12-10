#!/usr/bin/env node
/**
 * Standalone installer for AGY Bridge runtime files and host skill launchers.
 * Dependency-free Node.js 20+ module exporting async setup(flags).
 */

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import process from 'node:process';
import crypto from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SOURCE_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DEFAULT_INSTALL_DIR = path.join(os.homedir(), '.agy-bridge', 'install');
const MANIFEST_FILENAME = '.agy-bridge-manifest.json';
const SKILL_NAMES = ['agy-coordinator', 'agy-setup'];

function sha256(buffer) {
  return crypto.createHash('sha256').update(buffer).digest('hex');
}

function pathKey(targetPath) {
  const resolved = path.resolve(targetPath);
  return process.platform === 'win32' ? resolved.toLowerCase() : resolved;
}

function isSameOrAncestor(parentPath, childPath) {
  const rel = path.relative(pathKey(parentPath), pathKey(childPath));
  return rel === '' || (!rel.startsWith(`..${path.sep}`) && rel !== '..' && !path.isAbsolute(rel));
}

function pathsOverlap(a, b) {
  return isSameOrAncestor(a, b) || isSameOrAncestor(b, a);
}

function getAllowedOsTempSymlinks() {
  const allowed = new Set();
  if (process.platform === 'win32') return allowed;
  const tmpResolved = path.resolve(os.tmpdir());
  let current = tmpResolved;
  while (true) {
    try {
      if (fs.lstatSync(current).isSymbolicLink()) allowed.add(pathKey(current));
    } catch {
      break;
    }
    const parent = path.dirname(current);
    if (parent === current) break;
    current = parent;
  }
  return allowed;
}

const ALLOWED_OS_TMP_SYMLINKS = getAllowedOsTempSymlinks();

function resolveForOverlap(targetPath) {
  const resolved = path.resolve(targetPath);
  const tail = [];
  let current = resolved;
  while (true) {
    if (fs.existsSync(current)) {
      const real = fs.realpathSync(current);
      return tail.length ? path.join(real, ...tail.reverse()) : real;
    }
    const parent = path.dirname(current);
    if (parent === current) return resolved;
    tail.push(path.basename(current));
    current = parent;
  }
}

function assertNoSymlinkPath(targetPath, expectType = null) {
  const resolved = path.resolve(targetPath);
  const parsed = path.parse(resolved);
  const rest = resolved.slice(parsed.root.length);
  const segments = rest ? rest.split(path.sep).filter(Boolean) : [];

  let current = parsed.root;
  const prefixes = [current];
  for (const segment of segments) {
    current = path.join(current, segment);
    prefixes.push(current);
  }

  for (let i = 0; i < prefixes.length; i += 1) {
    const prefix = prefixes[i];
    let lstat;
    try {
      lstat = fs.lstatSync(prefix);
    } catch (error) {
      if (error.code === 'ENOENT') break;
      throw error;
    }

    const isLast = i === prefixes.length - 1;
    if (lstat.isSymbolicLink()) {
      if (!isLast && ALLOWED_OS_TMP_SYMLINKS.has(pathKey(prefix))) {
        const stat = fs.statSync(prefix);
        if (!stat.isDirectory()) throw new Error(`Expected directory along path: ${prefix}`);
        continue;
      }
      throw new Error(`Refusing symlink path: ${prefix}`);
    }

    if (!isLast) {
      if (!lstat.isDirectory()) throw new Error(`Expected directory along path: ${prefix}`);
    } else if (expectType === 'dir' && !lstat.isDirectory()) {
      throw new Error(`Expected directory at: ${prefix}`);
    } else if (expectType === 'file' && !lstat.isFile()) {
      throw new Error(`Expected regular file at: ${prefix}`);
    }
  }
}

function readVerifiedSourceFile(relPath) {
  const parts = relPath.split(path.sep).filter(Boolean);
  let current = SOURCE_ROOT;
  for (let i = 0; i < parts.length; i += 1) {
    current = path.join(current, parts[i]);
    const lstat = fs.lstatSync(current);
    if (lstat.isSymbolicLink()) {
      throw new Error(`Refusing symlink in source tree: ${current}`);
    }
    const isLast = i === parts.length - 1;
    if (!isLast && !lstat.isDirectory()) {
      throw new Error(`Expected source directory at: ${current}`);
    }
    if (isLast && !lstat.isFile()) {
      throw new Error(`Source file is not a regular file: ${current}`);
    }
  }
  return fs.readFileSync(current);
}

function resolveOptionPath(rawValue, flagName, defaultValue = null) {
  if (rawValue === undefined || rawValue === null) return defaultValue ? path.resolve(defaultValue) : null;
  if (typeof rawValue !== 'string' || !rawValue.trim()) {
    throw new Error(`${flagName} must be a non-empty path.`);
  }
  return path.resolve(rawValue);
}

function collectRuntimePlan(installDir, skillsDir) {
  const plan = [];
  const addEntry = (destPath, buffer) => {
    plan.push({ destPath, content: buffer, hash: sha256(buffer) });
  };

  const srcBinDir = path.join(SOURCE_ROOT, 'bin');
  const binLstat = fs.lstatSync(srcBinDir);
  if (binLstat.isSymbolicLink() || !binLstat.isDirectory()) {
    throw new Error(`Invalid source bin directory: ${srcBinDir}`);
  }
  const binEntries = fs.readdirSync(srcBinDir, { withFileTypes: true })
    .filter((entry) => entry.name.endsWith('.mjs') || entry.name.endsWith('.ps1'))
    .sort((a, b) => a.name.localeCompare(b.name));

  let hasBridge = false;
  for (const entry of binEntries) {
    if (entry.name === 'agy-bridge.mjs') hasBridge = true;
    const content = readVerifiedSourceFile(path.join('bin', entry.name));
    addEntry(path.join(installDir, 'bin', entry.name), content);
  }
  if (!hasBridge) throw new Error(`Missing runtime entrypoint: ${path.join(srcBinDir, 'agy-bridge.mjs')}`);

  for (const relPath of ['package.json', path.join('docs', 'commands.md'), 'README.md', 'LICENSE']) {
    const content = readVerifiedSourceFile(relPath);
    addEntry(path.join(installDir, relPath), content);
  }

  const installedBridgePath = path.join(installDir, 'bin', 'agy-bridge.mjs');
  const bridgeUrl = pathToFileURL(installedBridgePath).href;
  const launcherBuffer = Buffer.from(`#!/usr/bin/env node\nimport ${JSON.stringify(bridgeUrl)};\n`, 'utf8');

  const bundledSkillPaths = [];
  const skillPaths = [];

  for (const skillName of SKILL_NAMES) {
    const relSkillFile = path.join('skills', skillName, 'SKILL.md');
    const srcSkillFile = path.join(SOURCE_ROOT, relSkillFile);
    let skillExists = true;
    try {
      fs.lstatSync(srcSkillFile);
    } catch (error) {
      if (error.code === 'ENOENT' && skillName !== 'agy-coordinator') {
        skillExists = false;
      } else {
        throw error;
      }
    }
    if (!skillExists) continue;

    const skillContent = readVerifiedSourceFile(relSkillFile);
    // Keep each installed skill self-contained, including nested references.
    const references = [];
    const collectReferences = (relativeDir) => {
      const sourceDir = path.join(SOURCE_ROOT, relativeDir);
      const stat = fs.lstatSync(sourceDir);
      if (stat.isSymbolicLink() || !stat.isDirectory()) throw new Error(`Invalid skill reference directory: ${sourceDir}`);
      for (const entry of fs.readdirSync(sourceDir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
        const relativeFile = path.join(relativeDir, entry.name);
        if (entry.isDirectory()) collectReferences(relativeFile);
        else references.push({
          relative: path.relative(path.join('skills', skillName), relativeFile),
          content: readVerifiedSourceFile(relativeFile)
        });
      }
    };
    const referenceDir = path.join('skills', skillName, 'references');
    // lstat also detects dangling symlinks instead of silently skipping them.
    let hasReferences = true;
    try { fs.lstatSync(path.join(SOURCE_ROOT, referenceDir)); }
    catch (error) { if (error.code !== 'ENOENT') throw error; hasReferences = false; }
    if (hasReferences) collectReferences(referenceDir);
    const bundledRoot = path.join(installDir, 'skills', skillName);
    bundledSkillPaths.push(bundledRoot);
    addEntry(path.join(bundledRoot, 'SKILL.md'), skillContent);
    addEntry(path.join(bundledRoot, 'scripts', 'agy-bridge.mjs'), launcherBuffer);
    for (const reference of references) addEntry(path.join(bundledRoot, reference.relative), reference.content);

    if (skillsDir) {
      const hostRoot = path.join(skillsDir, skillName);
      skillPaths.push(hostRoot);
      addEntry(path.join(hostRoot, 'SKILL.md'), skillContent);
      addEntry(path.join(hostRoot, 'scripts', 'agy-bridge.mjs'), launcherBuffer);
      for (const reference of references) addEntry(path.join(hostRoot, reference.relative), reference.content);
    }
  }

  return { plan, installedBridgePath, bundledSkillPaths, skillPaths };
}

function readPreviousManifest(manifestPath) {
  assertNoSymlinkPath(manifestPath, 'file');
  if (!fs.existsSync(manifestPath)) return null;
  let parsed;
  try {
    parsed = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  } catch (error) {
    throw new Error(`Invalid install manifest at ${manifestPath}: ${error.message}`);
  }
  if (!parsed || typeof parsed !== 'object' || parsed.version !== 1 || !parsed.files || typeof parsed.files !== 'object' || Array.isArray(parsed.files)) {
    throw new Error(`Invalid install manifest structure at ${manifestPath}.`);
  }
  const byKey = new Map();
  for (const [filePath, entry] of Object.entries(parsed.files)) {
    const hash = typeof entry === 'string' ? entry : entry?.sha256;
    if (typeof hash !== 'string' || !hash) {
      throw new Error(`Invalid manifest hash entry for ${filePath} at ${manifestPath}.`);
    }
    byKey.set(pathKey(filePath), { path: filePath, sha256: hash });
  }
  return { raw: parsed, byKey };
}

function writeFileAtomic(destPath, content) {
  const dir = path.dirname(destPath);
  fs.mkdirSync(dir, { recursive: true });
  const tmpPath = path.join(dir, `.${path.basename(destPath)}.${process.pid}.${crypto.randomUUID()}.tmp`);
  try {
    fs.writeFileSync(tmpPath, content);
    fs.renameSync(tmpPath, destPath);
  } catch (error) {
    try { fs.unlinkSync(tmpPath); } catch {}
    throw error;
  }
}

export async function setup(flags = { values: {} }) {
  const values = flags?.values ?? {};
  const installDir = resolveOptionPath(values['--install-dir'], '--install-dir', DEFAULT_INSTALL_DIR);
  const skillsDir = resolveOptionPath(values['--skills-dir'], '--skills-dir', null);

  assertNoSymlinkPath(installDir, 'dir');
  if (skillsDir) assertNoSymlinkPath(skillsDir, 'dir');

  const realSource = resolveForOverlap(SOURCE_ROOT);
  const realInstall = resolveForOverlap(installDir);
  if (pathsOverlap(realInstall, realSource)) {
    throw new Error(`Refusing install directory overlapping source checkout: ${installDir}`);
  }
  if (skillsDir) {
    const realSkills = resolveForOverlap(skillsDir);
    if (pathsOverlap(realSkills, realSource)) {
      throw new Error(`Refusing skills directory overlapping source checkout: ${skillsDir}`);
    }
    if (pathsOverlap(realSkills, realInstall)) {
      throw new Error(`Refusing skills directory overlapping runtime install: ${skillsDir}`);
    }
  }

  const manifestPath = path.join(installDir, MANIFEST_FILENAME);
  const previousManifest = readPreviousManifest(manifestPath);
  const { plan, installedBridgePath, bundledSkillPaths, skillPaths } = collectRuntimePlan(installDir, skillsDir);

  const writes = [];
  for (const item of plan) {
    assertNoSymlinkPath(item.destPath, 'file');
    if (!fs.existsSync(item.destPath)) {
      writes.push(item);
      continue;
    }
    const existingHash = sha256(fs.readFileSync(item.destPath));
    if (existingHash === item.hash) continue;

    const prevEntry = previousManifest?.byKey.get(pathKey(item.destPath));
    if (!prevEntry) {
      throw new Error(`Refusing to overwrite unmanaged existing file: ${item.destPath}`);
    }
    if (prevEntry.sha256 !== existingHash) {
      throw new Error(`Refusing to overwrite modified managed file: ${item.destPath}`);
    }
    writes.push(item);
  }

  for (const item of writes) {
    writeFileAtomic(item.destPath, item.content);
  }

  let manifestChanged = !previousManifest || writes.length > 0;
  const mergedEntries = new Map(previousManifest ? previousManifest.byKey : []);
  for (const item of plan) {
    const key = pathKey(item.destPath);
    const prev = mergedEntries.get(key);
    if (!prev || prev.sha256 !== item.hash || prev.path !== item.destPath) {
      manifestChanged = true;
    }
    mergedEntries.set(key, { path: item.destPath, sha256: item.hash });
  }

  if (manifestChanged) {
    const files = {};
    for (const entry of mergedEntries.values()) {
      files[entry.path] = { sha256: entry.sha256 };
    }
    const manifestPayload = {
      version: 1,
      installDir,
      updatedAt: new Date().toISOString(),
      files,
    };
    writeFileAtomic(manifestPath, Buffer.from(`${JSON.stringify(manifestPayload, null, 2)}\n`, 'utf8'));
  }

  return {
    installDir,
    skillsDir,
    command: [process.execPath, installedBridgePath],
    manifestPath,
    bundledSkillPaths,
    skillPaths,
    changedFiles: writes.length,
  };
}

function parseCliArgs(argv) {
  const values = {};
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') return { help: true, values };
    if (arg === '--install-dir' || arg === '--skills-dir') {
      const value = argv[++i];
      if (!value || value.startsWith('--')) throw new Error(`Expected a value after ${arg}.`);
      values[arg] = value;
    } else {
      throw new Error(`Unknown option: ${arg}`);
    }
  }
  return { help: false, values };
}

function isMainModule() {
  if (!process.argv[1]) return false;
  try {
    return pathKey(fs.realpathSync(process.argv[1])) === pathKey(fs.realpathSync(fileURLToPath(import.meta.url)));
  } catch {
    return false;
  }
}

if (isMainModule()) {
  Promise.resolve()
    .then(async () => {
      const parsed = parseCliArgs(process.argv.slice(2));
      if (parsed.help) {
        console.log('Usage: node bin/setup.mjs [--install-dir <dir>] [--skills-dir <dir>]');
        return;
      }
      const result = await setup({ command: 'setup', values: parsed.values });
      console.log(JSON.stringify(result, null, 2));
    })
    .catch((error) => {
      console.error(JSON.stringify({ error: error.message }));
      process.exitCode = 1;
    });
}
