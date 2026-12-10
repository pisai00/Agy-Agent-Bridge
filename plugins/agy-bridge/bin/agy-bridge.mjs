#!/usr/bin/env node
/**
 * Codex-to-AGY bridge: run AGY headlessly, keep its event stream, and inspect
 * conversations without rewriting the coordinator's prompt.
 * Requires Node.js 20+ and an authenticated Antigravity CLI on PATH.
 */

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import process from 'node:process';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { createTaskWorktree, validateTaskWorktree, readTaskDiff } from './worktree.mjs';

const DEFAULT_STATE_DIR = path.join(os.homedir(), '.agy-bridge');
const VALUE_FLAGS = new Set([
  '--cwd', '--prompt', '--prompt-file', '--run-dir', '--from-run', '--conversation',
  '--model', '--agent', '--effort', '--mode', '--timeout', '--print-timeout', '--agy', '--state-dir', '--install-dir', '--skills-dir', '--base'
]);

function parseArgs(argv) {
  const [command = 'help', ...rest] = argv;
  const flags = { command, values: {} };
  for (let i = 0; i < rest.length; i += 1) {
    const arg = rest[i];
    if (arg === '--help' || arg === '-h') return { command: 'help', values: {} };
    if (VALUE_FLAGS.has(arg)) {
      const value = rest[++i];
      if (!value || value.startsWith('--')) throw new Error(`Expected a value after ${arg}.`);
      flags.values[arg] = value;
    } else if (['--follow', '--force', '--html', '--no-window', '--live', '--worktree'].includes(arg)) flags.values[arg] = true;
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
  catch (error) { throw new Error(`Could not read ${label} at ${filePath}: ${error.message}`); }
}

function absoluteDirectory(input, label) {
  const value = path.resolve(input);
  let stat;
  try { stat = fs.statSync(value); }
  catch (error) { throw new Error(`${label} does not exist: ${value} (${error.message})`); }
  if (!stat.isDirectory()) throw new Error(`${label} is not a directory: ${value}`);
  return value;
}

function durationMs(input) {
  const match = /^(\d+)(ms|s|m|h)$/.exec(input);
  if (!match) throw new Error(`Invalid duration "${input}". Use 30s, 5m, or 1h.`);
  const multiplier = { ms: 1, s: 1000, m: 60_000, h: 3_600_000 }[match[2]];
  const value = Number(match[1]) * multiplier;
  if (value <= 0 || value > 24 * 60 * 60 * 1000) throw new Error('Duration must be greater than 0 and no more than 24 hours.');
  return value;
}

function createRunDir(cwd, requested) {
  const runId = `${new Date().toISOString().replace(/[:.]/g, '-')}-${crypto.randomUUID().slice(0, 8)}`;
  const runDir = requested ? path.resolve(cwd, requested) : path.join(cwd, '.agy-runs', runId);
  fs.mkdirSync(path.dirname(runDir), { recursive: true });
  fs.mkdirSync(runDir); // Exclusive: preserve existing execution evidence.
  return { runId, runDir };
}

function safeId(value) {
  return value.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 140);
}

function processIsAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); return true; }
  catch (error) { return error.code === 'EPERM'; }
}

function claimConversation(stateDir, conversationId, runDir) {
  if (!conversationId) return null;
  const locksDir = path.join(stateDir, 'locks');
  fs.mkdirSync(locksDir, { recursive: true });
  const lockDir = path.join(locksDir, `${safeId(conversationId)}.lock`);
  try { fs.mkdirSync(lockDir); }
  catch (error) {
    if (error.code !== 'EEXIST') throw error;
    let owner = null;
    try { owner = readJson(path.join(lockDir, 'owner.json'), 'conversation lock'); } catch (_) {}
    if (owner && !processIsAlive(owner.pid)) {
      throw new Error(`A stale lock remains for conversation ${conversationId} (PID ${owner.pid}). Inspect ${owner.runDir}, then remove ${lockDir}.`);
    }
    throw new Error(`Conversation ${conversationId} already has an active writer${owner?.pid ? ` (PID ${owner.pid})` : ''}.`);
  }
  const ownerPath = path.join(lockDir, 'owner.json');
  const owner = { conversationId, runDir, pid: process.pid, startedAt: new Date().toISOString() };
  fs.writeFileSync(ownerPath, JSON.stringify(owner, null, 2), { flag: 'wx' });
  return { lockDir, ownerPath };
}

function releaseConversation(claim) {
  if (!claim) return;
  try {
    fs.unlinkSync(claim.ownerPath);
    fs.rmdirSync(claim.lockDir);
  } catch (_) {
    // Preserve any unexpected lock contents for manual inspection.
  }
}

function readPrompt(flags, cwd) {
  const prompt = flags.values['--prompt'];
  const promptFile = flags.values['--prompt-file'];
  if (Boolean(prompt) === Boolean(promptFile)) throw new Error('Provide exactly one of --prompt or --prompt-file.');
  if (promptFile) return fs.readFileSync(path.resolve(cwd, promptFile), 'utf8');
  return prompt;
}

function makeAgyArgs(prompt, flags, conversationId) {
  const v = flags.values;
  const args = ['-p', prompt, '--output-format', 'stream-json'];
  if (v['--model']) args.push('--model', v['--model']);
  if (v['--agent']) args.push('--agent', v['--agent']);
  if (v['--effort']) args.push('--effort', v['--effort']);
  if (v['--mode']) args.push('--mode', v['--mode']);
  if (conversationId) args.push('--conversation', conversationId);
  if (v['--print-timeout']) {
    if (v['--print-timeout'] !== '0s') durationMs(v['--print-timeout']);
    args.push('--print-timeout', v['--print-timeout']);
  }
  return args;
}

function openLogFiles(runDir) {
  return {
    stdout: fs.createWriteStream(path.join(runDir, 'stdout.log'), { flags: 'wx' }),
    stderr: fs.createWriteStream(path.join(runDir, 'stderr.log'), { flags: 'wx' }),
    events: fs.createWriteStream(path.join(runDir, 'events.ndjson'), { flags: 'wx' })
  };
}

function renderEvent(event, manifest, { showResponse = true } = {}) {
  if (event?.event === 'init') {
    manifest.conversationId = event.conversation_id || event.init?.conversation_id || null;
    manifest.actualModel = event.init?.model || manifest.requestedModel || null;
    process.stdout.write(`\n[AGY] session ${manifest.conversationId || '(id pending)'}\n`);
    return;
  }
  if (event?.event === 'result') {
    manifest.result = event.result || null;
    manifest.conversationId = event.result?.conversation_id || manifest.conversationId;
    if (!showResponse) return;
    const result = event.result || {};
    process.stdout.write(`\n[AGY result] ${result.status || 'unknown'}\n`);
    return;
  }
  if (event?.event !== 'step_update') return;
  const step = event.step_update || {};
  if (step.step_type === 'agent_response' && step.text_delta && showResponse) {
    process.stdout.write(step.text_delta);
    if (step.state === 'DONE') process.stdout.write('\n');
  } else if (step.step_type === 'tool') {
    const info = step.tool_info || {};
    const label = info.name || step.tool_name || 'tool';
    if (step.state === 'ACTIVE') process.stdout.write(`\n[tool] ${label} …\n`);
    if (step.state === 'DONE') process.stdout.write(`[tool] ${label}: ${info.error ? 'error' : 'done'}\n`);
  }
  if (step.subagent_info?.subagents) {
    for (const subagent of step.subagent_info.subagents) {
      process.stdout.write(`\n[subagent] ${subagent.role || subagent.type_name || 'agent'} ${subagent.conversation_id || ''}\n`);
    }
  } else if (step.step_type === 'checkpoint' && step.state === 'DONE') {
    process.stdout.write('[checkpoint]\n');
  }
}

function writeManifest(runDir, manifest) {
  const temp = path.join(runDir, `.manifest.${process.pid}.tmp`);
  fs.writeFileSync(temp, JSON.stringify(manifest, null, 2), 'utf8');
  for (let attempt = 0; ; attempt++) {
    try { fs.renameSync(temp, path.join(runDir, 'manifest.json')); break; }
    catch (error) {
      if (!['EPERM', 'EACCES', 'EBUSY'].includes(error.code) || attempt >= 39) throw error;
      // Windows readers/scanners can briefly hold a handle without delete sharing.
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
    }
  }
}

function emitEvent(line, files, manifest) {
  files.stdout.write(`${line}\n`);
  let event;
  try { event = JSON.parse(line); }
  catch (_) {
    manifest.parseWarnings += 1;
    return;
  }
  files.events.write(`${JSON.stringify(event)}\n`);
  renderEvent(event, manifest);
  if (['init', 'step_update', 'result'].includes(event?.event)) {
    manifest.lastActivityAt = new Date().toISOString();
    const step = event.step_update;
    if (step?.step_type === 'tool') manifest.currentTool = step.state === 'ACTIVE' ? (step.tool_info?.name || step.tool_name || 'tool') : null;
  }
  writeManifest(manifest.runDir, manifest);
}

async function execute(flags, mode) {
  const v = flags.values;
  let cwd = absoluteDirectory(v['--cwd'] || process.cwd(), '--cwd');
  let worktree = null;
  if (mode === 'resume' && (v['--worktree'] || v['--base'])) throw new Error('Resume inherits its recorded worktree; do not create a new one.');
  if (v['--base'] && !v['--worktree']) throw new Error('--base requires --worktree.');
  let conversationId = v['--conversation'] || null;
  let priorRunDir = null;
  if (mode === 'resume') {
    if (v['--from-run']) {
      priorRunDir = path.resolve(v['--from-run']);
      const prior = readJson(path.join(priorRunDir, 'manifest.json'), 'prior run manifest');
      if (prior.worktree) {
        validateTaskWorktree(prior.worktree, prior.cwd);
        if (v['--cwd'] && ![prior.cwd, prior.worktree.sourceCwd].some(p => fs.realpathSync.native(p) === fs.realpathSync.native(cwd))) throw new Error('Resume must use the recorded worktree workspace.');
        if (v['--conversation'] && v['--conversation'] !== prior.conversationId) throw new Error('Cannot change conversation when resuming an isolated task.');
        cwd = prior.cwd;
        worktree = prior.worktree;
      }
      conversationId ||= prior.conversationId;
      if (prior.status !== 'process_completed' && !v['--force']) {
        throw new Error(`Prior run status is ${prior.status}; inspect its transcript and pass --force only if you intend to resume it.`);
      }
    }
    if (!conversationId) throw new Error('Resume needs --conversation or --from-run with a conversation ID.');
  }
  if (mode === 'run' && conversationId) throw new Error('Use the resume command with --conversation to continue an existing AGY session.');

  const prompt = readPrompt(flags, cwd);
  if (v['--worktree']) {
    const isolated = createTaskWorktree(cwd, v['--base'] || 'HEAD');
    cwd = isolated.cwd;
    worktree = isolated.worktree;
    console.error(`[AGY bridge] Worktree retained at ${worktree.path}; base ${worktree.baseCommit}${worktree.sourceDirty ? '; original uncommitted changes were not copied' : ''}`);
  }

  const { runId, runDir } = createRunDir(cwd, v['--run-dir']);
  fs.writeFileSync(path.join(runDir, 'prompt.txt'), prompt, { flag: 'wx' });
  const requestedModel = v['--model'] || null;
  const args = makeAgyArgs(prompt, flags, conversationId);
  const stateDir = path.resolve(v['--state-dir'] || DEFAULT_STATE_DIR);
  const claim = claimConversation(stateDir, conversationId, runDir);
  const files = openLogFiles(runDir);
  const startedAt = new Date().toISOString();
  const manifest = {
    version: 1,
    controllerPid: process.pid,
    controlToken: crypto.randomUUID(),
    supportsCancel: true,
    runId,
    mode,
    status: 'running',
    command: v['--agy'] || 'agy',
    cwd,
    worktree,
    runDir,
    stateDir,
    priorRunDir,
    conversationId,
    requestedModel,
    requestedAgent: v['--agent'] || null,
    effort: v['--effort'] || null,
    executionMode: v['--mode'] || null,
    startedAt,
    endedAt: null,
    durationMs: null,
    pid: null,
    exitCode: null,
    signal: null,
    timedOut: false,
    parseWarnings: 0,
    result: null,
    logPaths: { prompt: 'prompt.txt', events: 'events.ndjson', stdout: 'stdout.log', stderr: 'stderr.log' }
  };
  writeManifest(runDir, manifest);
  if (process.platform === 'win32' && !v['--no-window']) {
    await openWindow(runDir).catch(error => console.error(`[viewer] ${error.message}`));
  }
  if (process.stdout.isTTY) process.stdout.write(`[AGY bridge] ${mode} ${runId}\n`);

  const agyPath = v['--agy'] || 'agy';
  return new Promise((resolve) => {
    let settled = false;
    let timedOut = false;
    let cancelled = false;
    let cancelForceTimer = null;
    let buffer = '';
    let timer = null;
    const timeout = v['--timeout'] ? durationMs(v['--timeout']) : null;
    const child = spawn(agyPath, args, {
      cwd,
      env: process.env,
      shell: false,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe']
    });
    manifest.pid = child.pid || null;
    writeManifest(runDir, manifest);
    const cancelTimer = setInterval(() => {
      if (settled || cancelled) return;
      let request;
      try { request = JSON.parse(fs.readFileSync(path.join(runDir, 'cancel-request.json'), 'utf8')); } catch { return; }
      if (request.runId !== runId || request.controlToken !== manifest.controlToken) return;
      cancelled = true;
      manifest.cancelRequestedAt = new Date().toISOString();
      manifest.remoteCancelVerified = false;
      writeManifest(runDir, manifest);
      // Only the controller signals its own live child, never a PID supplied by the UI.
      if (process.platform === 'win32') {
        const killer = spawn('taskkill.exe', ['/PID', String(child.pid), '/T', '/F'], { windowsHide: true, stdio: 'ignore' });
        killer.on('error', () => child.kill());
        killer.on('close', code => { if (code !== 0 && !settled) child.kill(); });
      } else child.kill('SIGTERM');
      cancelForceTimer = setTimeout(() => { if (!settled) child.kill('SIGKILL'); }, 5000);
      cancelForceTimer.unref();
    }, 250);
    if (timeout) {
      timer = setTimeout(() => {
        timedOut = true;
        child.kill('SIGTERM');
        const forceKill = setTimeout(() => child.kill('SIGKILL'), 5000);
        forceKill.unref();
      }, timeout);
    }
    child.stdout.setEncoding('utf8');
    child.stdout.on('data', (chunk) => {
      buffer += chunk;
      let newline;
      while ((newline = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, newline).replace(/\r$/, '');
        buffer = buffer.slice(newline + 1);
        if (line) emitEvent(line, files, manifest);
      }
    });
    child.stderr.setEncoding('utf8');
    child.stderr.on('data', (chunk) => {
      files.stderr.write(chunk);
      if (process.stderr.isTTY) process.stderr.write(chunk);
    });
    child.once('error', (error) => {
      if (settled) return;
      settled = true;
      if (timer) clearTimeout(timer);
      manifest.spawnError = error.message;
      finalize('failed', null, null);
    });
    child.once('close', (exitCode, signal) => {
      if (settled) return;
      settled = true;
      if (timer) clearTimeout(timer);
      if (buffer.trim()) emitEvent(buffer.trim(), files, manifest);
      const resultStatus = manifest.result?.status;
      const status = cancelled ? 'cancelled' : timedOut ? 'timed_out' : exitCode !== 0 ? 'process_failed' : resultStatus === 'SUCCESS' ? 'process_completed' : resultStatus ? 'agent_failed' : 'incomplete';
      finalize(status, exitCode, signal);
    });

    function finalize(status, exitCode, signal) {
      clearInterval(cancelTimer);
      if (cancelForceTimer) clearTimeout(cancelForceTimer);
      const endedAt = new Date().toISOString();
      Object.assign(manifest, {
        currentTool: null,
        endedAt,
        durationMs: Date.parse(endedAt) - Date.parse(startedAt),
        exitCode,
        signal,
        timedOut,
        status
      });
      files.stdout.end();
      files.stderr.end();
      files.events.end();
      writeManifest(runDir, manifest);
      releaseConversation(claim);
      process.stdout.write(`\n[AGY bridge] ${status}; run directory: ${runDir}\n`);
      if (manifest.conversationId) process.stdout.write(`[AGY bridge] conversation: ${manifest.conversationId}\n`);
      console.log(JSON.stringify(manifest, null, 2));
      if (status !== 'process_completed') process.exitCode = 1;
      resolve(manifest);
    }
  });
}

function loadEvents(runDir) {
  const file = path.join(runDir, 'events.ndjson');
  if (!fs.existsSync(file)) return [];
  return fs.readFileSync(file, 'utf8').split(/\r?\n/).filter(Boolean).map((line) => {
    try { return JSON.parse(line); } catch (_) { return null; }
  }).filter(Boolean);
}

function printEvent(event) {
  if (event.event === 'init') {
    process.stdout.write(`[session] ${event.conversation_id || event.init?.conversation_id || ''}\n`);
    return;
  }
  if (event.event === 'result') {
    process.stdout.write(`\n[result: ${event.result?.status || 'unknown'}]\n`);
    return;
  }
  if (event.event !== 'step_update') return;
  const step = event.step_update || {};
  if (step.step_type === 'user_input') process.stdout.write('\n[AGY user-input event]\n');
  if (step.step_type === 'agent_response' && step.text_delta) process.stdout.write(step.text_delta);
  if (step.step_type === 'tool') {
    const tool = step.tool_info || {};
    process.stdout.write(`\n[tool ${tool.name || step.tool_name || 'tool'}: ${step.state || 'unknown'}]`);
    if (tool.error?.message) process.stdout.write(` ${tool.error.message}`);
    process.stdout.write('\n');
  }
  if (step.subagent_info?.subagents) {
    for (const subagent of step.subagent_info.subagents) {
      process.stdout.write(`[subagent] ${subagent.role || subagent.type_name || 'agent'} ${subagent.conversation_id || ''}\n`);
    }
  }
}

function printTranscript(flags) {
  const runDir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
  const manifest = readJson(path.join(runDir, 'manifest.json'), 'manifest');
  console.log(`Run ${manifest.runId} · ${manifest.status} · ${manifest.startedAt}`);
  console.log(`Workspace: ${manifest.cwd}`);
  if (manifest.conversationId) console.log(`AGY conversation: ${manifest.conversationId}`);
  console.log('\n[coordinator prompt]\n');
  process.stdout.write(fs.readFileSync(path.join(runDir, 'prompt.txt'), 'utf8'));
  console.log('\n\n[AGY transcript]\n');
  for (const event of loadEvents(runDir)) printEvent(event);
}

async function openWindow(runDir) {
  const script = fileURLToPath(new URL('./viewer.ps1', import.meta.url));
  const executable = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
  // Start-Process creates the desktop viewer independently of Node's detached
  // console process. Encode fixed launcher code and quote all path values as data.
  const psLiteral = value => `'${value.replace(/'/g, "''")}'`;
  const windowsArg = value => `"${value.replace(/(\\*)"/g, '$1$1\\"').replace(/(\\+)$/, '$1$1')}"`;
  const argumentsText = ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', script, '-RunDir', runDir].map(windowsArg).join(' ');
  const launcher = `$ErrorActionPreference='Stop'; $viewer = Start-Process -FilePath ${psLiteral(executable)} -ArgumentList ${psLiteral(argumentsText)} -WindowStyle Hidden -PassThru; $viewer.Id`;
  const encoded = Buffer.from(launcher, 'utf16le').toString('base64');
  const pidText = await new Promise((resolve, reject) => {
    const child = spawn(executable, ['-NoProfile', '-EncodedCommand', encoded], {
      windowsHide: true, shell: false, stdio: ['ignore', 'pipe', 'pipe']
    });
    let output = '', errors = '';
    child.stdout.on('data', chunk => { output += chunk; });
    child.stderr.on('data', chunk => { errors += chunk; });
    child.once('error', reject);
    child.once('close', code => code === 0 ? resolve(output.trim()) : reject(new Error(`Viewer launcher failed (${code}): ${errors}`)));
  });
  console.log(`[viewer] Requested AGY Workbench (launcher ${pidText}); reuses an existing window when available. Diagnostics: ${path.join(runDir, 'viewer.log')}`);
}

function view(flags) {
  const runDir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
  readJson(path.join(runDir, 'manifest.json'), 'manifest');
  if (process.platform === 'win32' && !flags.values['--html']) return openWindow(runDir);
  return renderHtml(flags);
}

function renderHtml(flags) {
  const runDir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
  const manifest = readJson(path.join(runDir, 'manifest.json'), 'manifest');
  const prompt = fs.readFileSync(path.join(runDir, 'prompt.txt'), 'utf8');
  const events = loadEvents(runDir);
  const data = JSON.stringify({ manifest, prompt, events }).replace(/</g, '\\u003c');
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>AGY conversation ${manifest.runId}</title>
<style>
:root{color-scheme:light dark;font:15px/1.55 system-ui,sans-serif}body{margin:0;background:#10131a;color:#e7eaf0}main{max-width:920px;margin:auto;padding:28px 18px 64px}h1{font-size:1.35rem}.meta{color:#aab2c0;font-size:.9rem;margin-bottom:24px}.bubble{white-space:pre-wrap;border:1px solid #343b49;border-radius:14px;padding:14px 16px;margin:12px 0;background:#191e28;overflow-wrap:anywhere}.user{background:#202c3d;margin-left:9%}.agent{margin-right:9%}.tool{font-family:ui-monospace,monospace;font-size:.88rem}.label{color:#a9b8d0;font-size:.78rem;text-transform:uppercase;letter-spacing:.06em;margin-bottom:5px}.result{border-left:4px solid #62c899}.error{border-left:4px solid #ef7777}details{margin-top:8px}pre{white-space:pre-wrap;overflow-wrap:anywhere}.toolbar{position:sticky;top:0;background:#10131a;padding:8px 0}button{padding:7px 10px;border-radius:8px;border:1px solid #596173;background:#202634;color:inherit;cursor:pointer}
</style></head><body><main><div class="toolbar"><button id="toggle">Collapse tool details</button></div><h1 id="title"></h1><div class="meta" id="meta"></div><section id="thread"></section></main>
<script>const data=${data};const esc=(s)=>String(s??'');document.title='AGY conversation '+data.manifest.runId;document.getElementById('title').textContent='AGY conversation';document.getElementById('meta').textContent=[data.manifest.status,data.manifest.cwd,data.manifest.conversationId?'Conversation '+data.manifest.conversationId:''].filter(Boolean).join(' · ');const thread=document.getElementById('thread');function card(label,text,kind='bubble'){const box=document.createElement('article');box.className='bubble '+kind;const head=document.createElement('div');head.className='label';head.textContent=label;const body=document.createElement('div');body.textContent=esc(text);box.append(head,body);thread.append(box);return box;}card('Coordinator prompt',data.prompt,'bubble user');const responses=new Map();for(const event of data.events){if(event.event==='step_update'){const s=event.step_update||{};if(s.step_type==='agent_response'&&s.text_delta){const key=s.step_index;let el=responses.get(key);if(!el){el=card('AGY', '', 'bubble agent');responses.set(key,el);}el.lastChild.textContent+=s.text_delta;}else if(s.step_type==='tool'){const t=s.tool_info||{};const body=[t.name||s.tool_name||'Tool',t.parameters?JSON.stringify(t.parameters,null,2):'',t.output?'Output:\\n'+t.output:'',t.error?'Error: '+(t.error.message||JSON.stringify(t.error)):''].filter(Boolean).join('\\n\\n');const el=card('Tool · '+(s.state||'update'),body,'bubble tool'+(t.error?' error':''));el.dataset.tool='true';const details=document.createElement('details');details.open=false;const summary=document.createElement('summary');summary.textContent='Show details';const pre=document.createElement('pre');pre.textContent=body;details.append(summary,pre);el.replaceChildren(el.firstChild,details);}if(s.subagent_info?.subagents){for(const a of s.subagent_info.subagents)card('Subagent · '+(a.role||a.type_name||'agent'),[a.conversation_id,a.log_uri].filter(Boolean).join('\\n'),'bubble tool');}}else if(event.event==='result'){card('Result · '+(event.result?.status||'unknown'),[event.result?.error?.message].filter(Boolean).join(' '),'bubble result');}}let shown=true;document.getElementById('toggle').onclick=()=>{shown=!shown;document.querySelectorAll('[data-tool="true"]').forEach(x=>x.style.display=shown?'':'none');};</script></body></html>`;
  const output = path.join(runDir, 'transcript.html');
  fs.writeFileSync(output, html, { flag: 'w' });
  console.log(output);
}

async function watch(flags) {
  const runDir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
  const eventFile = path.join(runDir, 'events.ndjson');
  let offset = 0;
  let pending = '';
  let end = false;
  const readNew = () => {
    if (!fs.existsSync(eventFile)) return;
    const fd = fs.openSync(eventFile, 'r');
    try {
      const stat = fs.fstatSync(fd);
      if (stat.size <= offset) return;
      const chunk = Buffer.alloc(stat.size - offset);
      fs.readSync(fd, chunk, 0, chunk.length, offset);
      offset = stat.size;
      pending += chunk.toString('utf8');
      let index;
      while ((index = pending.indexOf('\n')) >= 0) {
        const line = pending.slice(0, index);
        pending = pending.slice(index + 1);
        if (!line) continue;
        try { printEvent(JSON.parse(line)); } catch (_) {}
      }
    } finally { fs.closeSync(fd); }
  };
  readNew();
  let manifest = readJson(path.join(runDir, 'manifest.json'), 'manifest');
  if (!flags.values['--follow'] || manifest.status !== 'running') return;
  process.stdout.write('\n[watching live AGY events; Ctrl+C to stop]\n');
  while (!end) {
    await new Promise((resolve) => setTimeout(resolve, 300));
    readNew();
    manifest = readJson(path.join(runDir, 'manifest.json'), 'manifest');
    end = manifest.status !== 'running' || !processIsAlive(manifest.pid) || (manifest.supportsCancel && !processIsAlive(manifest.controllerPid));
  }
  if (pending.trim()) {
    try { printEvent(JSON.parse(pending)); } catch (_) {}
  }
  const finalStatus = manifest.status === 'running' ? 'interrupted' : manifest.status;
  process.stdout.write(`\n[run ${finalStatus}]\n`);
}

function cancel(flags) {
  const runDir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
  const m = readJson(path.join(runDir, 'manifest.json'), 'manifest');
  if (m.status !== 'running' || !m.supportsCancel || !processIsAlive(m.controllerPid)) throw new Error('This run has no active cancellable controller.');
  const target = path.join(runDir, 'cancel-request.json');
  const temp = `${target}.${process.pid}.tmp`;
  fs.writeFileSync(temp, JSON.stringify({ runId: m.runId, controlToken: m.controlToken }));
  fs.renameSync(temp, target);
  console.log(JSON.stringify({ status: 'cancel_requested', runDir, remoteCancelVerified: false }));
}

function status(flags) {
  const runDir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
  const manifest = readJson(path.join(runDir, 'manifest.json'), 'manifest');
  const live = manifest.status === 'running' && processIsAlive(manifest.pid) && (!manifest.supportsCancel || processIsAlive(manifest.controllerPid));
  const effectiveStatus = manifest.status === 'running' && !live ? 'interrupted' : manifest.status;
  console.log(JSON.stringify({ ...manifest, status: effectiveStatus, isProcessRunning: live }, null, 2));
}

function help() {
  console.log(`AGY Bridge — let a coordinator call and inspect Antigravity CLI\n\nCommands:\n  setup       Install runtime and optional coordinator skills locally\n  doctor      Diagnose prerequisites; --live verifies an AGY response\n  run         Start one AGY headless turn and save its event stream\n  resume      Continue an AGY conversation by ID or from a prior run\n  diff        Read isolated worktree changes against the task base\n  status      Read run status and check whether its process is alive\n  cancel      Request local cancellation; retain evidence\n  watch       Read a transcript; add --follow to follow a live run\n  transcript  Print the saved conversation in readable form\n  view        Open a native Windows window (HTML export elsewhere)\n\nRun/resume options:\n  --cwd <dir>                 Project directory (default: current directory)\n  --prompt <text>             Pass the coordinator's prompt unchanged\n  --prompt-file <file>        Read the coordinator's prompt from a file\n  --run-dir <new-dir>         Choose a new run directory (default: .agy-runs/<run-id>)\n  --worktree                  Create an isolated worktree for a new task\n  --base <commit-ish>         Worktree base (default: HEAD); uncommitted changes are not copied\n  --model <id> --agent <id> --effort <level> --mode <mode>\n  --conversation <id>         Resume this AGY conversation ID\n  --from-run <dir>            Resume the conversation recorded in a previous run\n  --timeout <duration>        Stop the local process after 30s, 5m, or 1h\n  --print-timeout <duration>  Pass AGY's own print timeout\n  --agy <path>                AGY executable (default: agy)\n\nSetup/diagnostic options:\n  --install-dir <dir>         Runtime destination (default: ~/.agy-bridge/install)\n  --skills-dir <dir>          Host skill root for installing both bridge skills\n  --live                      Make a real diagnostic AGY request (doctor)\n\nInspection options:\n  --run-dir <dir>             Run directory created by run/resume\n  --no-window                 Disable automatic Windows viewer for run/resume\n  --html                      Export HTML instead of opening a window (view)\n  --follow                    Continue watching while a run is active\n\nThe bridge does not generate or rewrite task prompts. It stores prompts and AGY event logs locally; treat run directories as sensitive.`);
}

async function main() {
  const flags = parseArgs(process.argv.slice(2));
  switch (flags.command) {
    case 'setup': {
      const { setup } = await import('./setup.mjs');
      console.log(JSON.stringify(await setup(flags), null, 2));
      return;
    }
    case 'doctor': {
      const { doctor } = await import('./doctor.mjs');
      const report = await doctor(flags);
      console.log(JSON.stringify(report, null, 2));
      if (!report.ok) process.exitCode = 1;
      return;
    }
    case 'help': return help();
    case 'run': return execute(flags, 'run');
    case 'resume': return execute(flags, 'resume');
    case 'status': return status(flags);
    case 'cancel': return cancel(flags);
    case 'diff': {
      const dir = absoluteDirectory(required(flags, '--run-dir'), '--run-dir');
      console.log(JSON.stringify(readTaskDiff(readJson(path.join(dir, 'manifest.json'), 'manifest')), null, 2));
      return;
    }
    case 'watch': return watch(flags);
    case 'transcript': return printTranscript(flags);
    case 'view': return view(flags);
    default: throw new Error(`Unknown command "${flags.command}". Run "agy-bridge help".`);
  }
}

main().catch((error) => {
  console.error(JSON.stringify({ error: error.message }));
  process.exitCode = 1;
});
