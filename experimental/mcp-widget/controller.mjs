import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import { createReader } from './snapshot.mjs';
import { readTaskDiff } from '../../bin/worktree.mjs';

const bridge = fileURLToPath(new URL('../../bin/agy-bridge.mjs', import.meta.url));
const alive = pid => { try { if (!Number.isInteger(pid) || pid < 1) return false; process.kill(pid, 0); return true; } catch { return false; } };
const invoke = promisify(execFile);

export function createController(mode, directory, runtime = {}) {
  const configured = fs.realpathSync(directory);
  const root = mode === '--runs-root' ? configured : path.dirname(configured);
  let selected = mode === '--run-dir' ? configured : null;
  let pending = null, error = null, cancelling = null;
  const receipts = new Map();
  function current() {
    if (selected) return selected;
    return fs.readdirSync(root, { withFileTypes: true })
      .filter(e => e.isDirectory() && !e.name.startsWith('.'))
      .map(e => path.join(root, e.name))
      .filter(p => fs.realpathSync(p) === p && fs.existsSync(path.join(p, 'manifest.json')))
      .sort((a,b) => fs.statSync(b).birthtimeMs - fs.statSync(a).birthtimeMs)[0];
  }
  function manifest(dir) {
    if (fs.realpathSync(dir) !== dir) throw new Error('Linked run directories are not supported');
    const file = path.join(dir, 'manifest.json');
    if (fs.realpathSync(file) !== file) throw new Error('Linked manifests are not supported');
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  }
  function snapshot() {
    if (pending && fs.existsSync(path.join(pending.dir, 'manifest.json'))) {
      selected = pending.dir; pending = null;
    }
    const dir = current();
    if (!dir) return { runId: 'waiting', status: 'waiting', cards: [], revision: 'waiting', readAt: new Date().toISOString(), controls: {} };
    const data = createReader(dir)();
    const m = manifest(dir);
    data.worktree = m.worktree || null;
    const turns = [{dir, data}];
    const seen = new Set([dir]);
    let prior = m.priorRunDir;
    while (prior && turns.length < 30) {
      prior = path.resolve(prior);
      if (path.dirname(prior) !== root || seen.has(prior) || !fs.existsSync(prior) || fs.realpathSync(prior) !== prior) break;
      const pm = manifest(prior);
      if (pm.conversationId !== m.conversationId || pm.cwd !== m.cwd) break;
      seen.add(prior);
      turns.unshift({dir:prior,data:createReader(prior)()});
      prior = pm.priorRunDir;
    }
    data.cards = turns.flatMap(turn => turn.data.cards.map(card => ({...card,id:`${turn.data.runId}:${card.id}`})));
    data.revision = crypto.createHash('sha256').update(turns.map(t=>t.data.revision).join(':')).digest('hex');
    const live = (runtime.alive || alive)(m.controllerPid);
    if (data.status === 'running' && !live) data.status = 'interrupted';
    data.controls = {
      canResume: !pending && data.status === 'process_completed' && !!m.conversationId,
      canCancel: !pending && data.status === 'running' && !!m.supportsCancel && live && cancelling !== m.runId,
      pending: !!pending, cancelling: cancelling === m.runId && data.status === 'running', error,
    };
    if (pending) data.status = 'launching';
    return data;
  }
  function target(runId) {
    const dir = current();
    if (!dir || manifest(dir).runId !== runId) throw new Error('The selected run changed. Refresh before trying again.');
    return dir;
  }
  async function resume({ runId, text, requestId }) {
    if (typeof text !== 'string' || !text.trim() || Buffer.byteLength(text) > 1024 * 1024) throw new Error('Enter a message up to 1 MiB.');
    const receipt = receipts.get(requestId);
    if (receipt) {
      if (receipt.runId !== runId || receipt.text !== text) throw new Error('Request ID was already used for another message.');
      return snapshot();
    }
    const from = target(runId);
    if (!snapshot().controls.canResume) throw new Error('Only a completed, inactive conversation can be resumed.');
    const m = manifest(from);
    const id = crypto.randomUUID();
    const submission = path.join(from, 'widget-submissions');
    fs.mkdirSync(submission, { recursive: true });
    if (fs.realpathSync(submission) !== submission) throw new Error('Linked submission directories are not supported');
    const prompt = path.join(submission, `${id}.txt`);
    fs.writeFileSync(prompt, text, { flag: 'wx', encoding: 'utf8' });
    const dir = path.join(root, `widget-${Date.now()}-${id}`);
    const args = [bridge, 'resume', '--from-run', from, '--cwd', m.cwd, '--prompt-file', prompt, '--run-dir', dir, '--no-window'];
    for (const [flag, value] of [['--agy',m.command],['--state-dir',m.stateDir],['--model',m.requestedModel],['--agent',m.requestedAgent],['--effort',m.effort],['--mode',m.executionMode]]) if (value) args.push(flag, value);
    pending = { dir }; error = null;
    const log = fs.openSync(path.join(submission, `${id}.log`), 'wx');
    try {
      const child = (runtime.spawn || spawn)(process.execPath, args, { shell: false, windowsHide: true, detached: true, stdio: ['ignore',log,log] });
      await new Promise((resolve,reject) => { child.once('spawn',resolve); child.once('error',reject); });
      receipts.set(requestId, { runId, text });
      child.once('exit', code => {
        if (pending?.dir === dir && !fs.existsSync(path.join(dir,'manifest.json'))) { pending = null; error = `AGY launch ended before creating a run (exit ${code}). Inspect submission logs.`; }
      });
      child.unref();
    } catch (e) { pending = null; error = e.message; throw e; }
    finally { fs.closeSync(log); }
    return snapshot();
  }
  async function cancel({ runId }) {
    const dir = target(runId);
    if (cancelling === runId) return snapshot();
    if (!snapshot().controls.canCancel) throw new Error('This run has no active cancellable controller.');
    cancelling = runId;
    try { await (runtime.invoke || invoke)(process.execPath,[bridge,'cancel','--run-dir',dir],{windowsHide:true,timeout:10000}); }
    catch(e) { cancelling = null; throw new Error('Cancellation request failed. Refresh to check the task status.'); }
    return snapshot();
  }
  function diff({runId}) { return {runId, ...readTaskDiff(manifest(target(runId)))}; }
  return { snapshot, resume, cancel, diff };
}
