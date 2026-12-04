#!/usr/bin/env node
/**
 * Generic, dependency-free runner for agent CLIs configured with JSON profiles.
 * Node.js 20+; child processes are launched without a shell.
 */

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import process from 'node:process';
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';

const DEFAULT_STATE_DIR = path.join(os.homedir(), '.agent-runner');
const PLACEHOLDERS = ['cwd', 'prompt', 'promptFile', 'runDir', 'model', 'effort', 'conversationId'];

function parseArgs(argv) {
  const [command = 'help', ...rest] = argv;
  const flags = { command, values: {}, args: [] };
  const valueFlags = new Set([
    '--profile', '--cwd', '--prompt-file', '--run-dir', '--from-run', '--conversation-id',
    '--model', '--effort', '--timeout', '--state-dir'
  ]);
  for (let i = 0; i < rest.length; i += 1) {
    const arg = rest[i];
    if (arg === '--help' || arg === '-h') return { command: 'help', values: {}, args: [] };
    if (valueFlags.has(arg)) {
      const value = rest[++i];
      if (!value || value.startsWith('--')) throw new Error(`Expected a value after ${arg}.`);
      flags.values[arg] = value;
    } else if (arg === '--force') flags.values[arg] = true;
    else throw new Error(`Unknown option: ${arg}`);
  }
  return flags;
}

function required(flags, key) {
  const value = flags.values[key];
  if (!value) throw new Error(`${key} is required.`);
  return value;
}

function readJson(filePath, label) {
  try { return JSON.parse(fs.readFileSync(filePath, 'utf8')); }
  catch (error) { throw new Error(`Could not read ${label} ${filePath}: ${error.message}`); }
}

function loadProfile(filePath) {
  const profile = readJson(path.resolve(filePath), 'profile');
  if (!profile || typeof profile.command !== 'string' || !profile.command.trim()) {
    throw new Error('Profile must define a non-empty "command" string.');
  }
  if (!Array.isArray(profile.args) || profile.args.some((arg) => typeof arg !== 'string')) {
    throw new Error('Profile must define "args" as an array of strings.');
  }
  if (profile.resumeArgs !== undefined && (!Array.isArray(profile.resumeArgs) || profile.resumeArgs.some((arg) => typeof arg !== 'string'))) {
    throw new Error('Profile "resumeArgs" must be an array of strings.');
  }
  if (profile.env !== undefined && (!profile.env || typeof profile.env !== 'object' || Array.isArray(profile.env))) {
    throw new Error('Profile "env" must be an object of environment variable names and values.');
  }
  return profile;
}

function interpolate(template, values) {
  return template.replace(/\{([A-Za-z][A-Za-z0-9]*)\}/g, (match, key) => {
    if (!PLACEHOLDERS.includes(key)) throw new Error(`Unsupported profile placeholder: ${match}`);
    return values[key] ?? '';
  });
}

function parseDuration(input = '10m') {
  const match = /^(\d+)(ms|s|m|h)$/.exec(input);
  if (!match) throw new Error(`Invalid timeout "${input}". Use a value such as 30s, 5m, or 1h.`);
  const multiplier = { ms: 1, s: 1000, m: 60_000, h: 3_600_000 }[match[2]];
  const value = Number(match[1]) * multiplier;
  if (value <= 0 || value > 24 * 60 * 60 * 1000) throw new Error('Timeout must be greater than 0 and no more than 24 hours.');
  return value;
}

function createRunDirectory(runDir) {
  const absolute = path.resolve(runDir);
  fs.mkdirSync(path.dirname(absolute), { recursive: true });
  fs.mkdirSync(absolute); // Exclusive by design: never overwrite prior evidence.
  return absolute;
}

function pidIsAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); return true; }
  catch (error) { return error.code === 'EPERM'; }
}

function safeConversationId(id) {
  return id.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 120);
}

function claimConversation(stateDir, conversationId, runDir) {
  if (!conversationId) return null;
  const dir = path.join(stateDir, 'conversations');
  fs.mkdirSync(dir, { recursive: true });
  const lockDir = path.join(dir, `${safeConversationId(conversationId)}.lock`);
  const file = path.join(lockDir, 'owner.json');
  const state = { conversationId, status: 'running', pid: process.pid, runDir, startedAt: new Date().toISOString() };
  try { fs.mkdirSync(lockDir); }
  catch (error) {
    if (error.code !== 'EEXIST') throw error;
    let holder = null;
    try { holder = readJson(file, 'conversation lock'); } catch (_) {}
    if (holder && !pidIsAlive(holder.pid)) {
      throw new Error(`A stale conversation lock remains for PID ${holder.pid}. Inspect its run directory, then remove "${lockDir}" before retrying.`);
    }
    throw new Error(`Conversation is already claimed${holder?.pid ? ` by PID ${holder.pid}` : ''}; refusing a second writer.`);
  }
  try { fs.writeFileSync(file, JSON.stringify(state, null, 2), { flag: 'wx' }); }
  catch (error) { fs.rmdirSync(lockDir); throw error; }
  return { file, lockDir, state };
}

function finishConversation(claim, status, manifest) {
  if (!claim) return;
  const final = { ...claim.state, status, endedAt: manifest.endedAt, runDir: manifest.runDir };
  fs.writeFileSync(claim.file, JSON.stringify(final, null, 2));
  fs.unlinkSync(claim.file);
  fs.rmdirSync(claim.lockDir);
}

function runProcess({ profile, flags, mode, prompt, runDir, prior }) {
  const v = flags.values;
  const conversationId = v['--conversation-id'] || prior?.conversationId || '';
  const values = {
    cwd: path.resolve(required(flags, '--cwd')),
    prompt,
    promptFile: v['--prompt-file'] ? path.resolve(v['--prompt-file']) : '',
    runDir,
    model: v['--model'] || '',
    effort: v['--effort'] || '',
    conversationId
  };
  const templates = mode === 'resume' ? profile.resumeArgs : profile.args;
  if (!templates) throw new Error('This profile does not define "resumeArgs" for resume runs.');
  const args = templates.map((arg) => interpolate(arg, values));
  const timeoutMs = parseDuration(v['--timeout'] || '10m');
  const stateDir = path.resolve(v['--state-dir'] || DEFAULT_STATE_DIR);
  const claim = claimConversation(stateDir, conversationId, runDir);
  const outputPath = path.join(runDir, 'stdout.log');
  const errorPath = path.join(runDir, 'stderr.log');
  const stdout = fs.createWriteStream(outputPath, { flags: 'wx' });
  const stderr = fs.createWriteStream(errorPath, { flags: 'wx' });
  const startedAt = new Date().toISOString();
  const manifest = {
    version: 1, runner: 'agent-runner', mode, command: profile.command, args,
    cwd: values.cwd, runDir, conversationId: conversationId || null,
    model: v['--model'] || null, effort: v['--effort'] || null,
    startedAt, endedAt: null, durationMs: null, pid: null, exitCode: null,
    signal: null, timedOut: false, status: 'running',
    logPaths: { prompt: 'prompt.txt', stdout: 'stdout.log', stderr: 'stderr.log' }
  };
  fs.writeFileSync(path.join(runDir, 'manifest.json'), JSON.stringify(manifest, null, 2), { flag: 'wx' });

  return new Promise((resolve, reject) => {
    let settled = false;
    let timedOut = false;
    const child = spawn(profile.command, args, {
      cwd: values.cwd,
      env: { ...process.env, ...Object.fromEntries(Object.entries(profile.env || {}).map(([k, val]) => [k, interpolate(String(val), values)])) },
      shell: false,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe']
    });
    manifest.pid = child.pid || null;
    fs.writeFileSync(path.join(runDir, 'manifest.json'), JSON.stringify(manifest, null, 2));
    child.stdout.pipe(stdout);
    child.stderr.pipe(stderr);
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill('SIGTERM');
      const forceKill = setTimeout(() => child.kill('SIGKILL'), 5000);
      forceKill.unref();
    }, timeoutMs);

    child.once('error', (error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      const endedAt = new Date().toISOString();
      Object.assign(manifest, { endedAt, durationMs: Date.parse(endedAt) - Date.parse(startedAt), status: 'failed', spawnError: error.message });
      stdout.end(); stderr.end();
      fs.writeFileSync(path.join(runDir, 'manifest.json'), JSON.stringify(manifest, null, 2));
      finishConversation(claim, 'failed', manifest);
      resolve(manifest);
    });

    child.once('close', (exitCode, signal) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      const endedAt = new Date().toISOString();
      const status = timedOut ? 'timed_out' : exitCode === 0 ? 'process_completed' : 'process_failed';
      Object.assign(manifest, { endedAt, durationMs: Date.parse(endedAt) - Date.parse(startedAt), exitCode, signal, timedOut, status });
      stdout.end(); stderr.end();
      fs.writeFileSync(path.join(runDir, 'manifest.json'), JSON.stringify(manifest, null, 2));
      finishConversation(claim, status, manifest);
      resolve(manifest);
    });
  });
}

async function execute(flags, mode) {
  const v = flags.values;
  const profile = loadProfile(required(flags, '--profile'));
  const cwd = path.resolve(required(flags, '--cwd'));
  if (!fs.statSync(cwd).isDirectory()) throw new Error(`Working directory is not a directory: ${cwd}`);

  let prior = null;
  let promptFile = v['--prompt-file'];
  if (mode === 'resume') {
    const priorDir = path.resolve(required(flags, '--from-run'));
    prior = readJson(path.join(priorDir, 'manifest.json'), 'prior manifest');
    if (prior.status === 'running' && pidIsAlive(prior.pid)) throw new Error('Prior run still has a live process; refusing to resume.');
    if (!['process_completed'].includes(prior.status) && !v['--force']) {
      throw new Error(`Prior process status is ${prior.status}; inspect its logs and pass --force only after reviewing the evidence.`);
    }
    if (!prior.conversationId && !v['--conversation-id']) throw new Error('Resume needs --conversation-id or a conversationId in the prior manifest.');
  }
  if (!promptFile) throw new Error('--prompt-file is required.');
  const prompt = fs.readFileSync(path.resolve(promptFile), 'utf8');
  const runDir = createRunDirectory(required(flags, '--run-dir'));
  fs.copyFileSync(path.resolve(promptFile), path.join(runDir, 'prompt.txt'));
  const manifest = await runProcess({ profile, flags, mode, prompt, runDir, prior });
  console.log(JSON.stringify(manifest, null, 2));
  if (!['process_completed'].includes(manifest.status)) process.exitCode = 1;
}

function status(flags) {
  const runDir = path.resolve(required(flags, '--run-dir'));
  const manifest = readJson(path.join(runDir, 'manifest.json'), 'manifest');
  const active = manifest.status === 'running' && pidIsAlive(manifest.pid);
  const resolvedStatus = manifest.status === 'running' && !active ? 'interrupted' : manifest.status;
  console.log(JSON.stringify({ ...manifest, status: resolvedStatus, isProcessRunning: active }, null, 2));
}

function help() {
  console.log(`Generic Agent Runner\n\nCommands:\n  run      Start a task with a JSON profile\n  resume   Continue using profile.resumeArgs and prior conversation ID\n  status   Read a run manifest and check whether its process is alive\n\nRequired for run:\n  --profile <file> --cwd <absolute-path> --prompt-file <file> --run-dir <new-directory>\n\nOptional:\n  --model <id> --effort <level> --timeout <30s|5m|1h> --conversation-id <id>\n  --state-dir <directory>\n\nResume:\n  resume --profile <file> --cwd <path> --prompt-file <file> --run-dir <new-directory> --from-run <prior-directory>\n  Add --force only after inspecting the prior run. See profiles/command-template.example.json for configuration.`);
}

async function main() {
  const flags = parseArgs(process.argv.slice(2));
  if (flags.command === 'help') return help();
  if (flags.command === 'status') return status(flags);
  if (flags.command === 'run' || flags.command === 'resume') return execute(flags, flags.command);
  throw new Error(`Unknown command: ${flags.command}`);
}

main().catch((error) => {
  console.error(JSON.stringify({ error: error.message }));
  process.exitCode = 1;
});
