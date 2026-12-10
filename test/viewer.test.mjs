import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

test('viewer preserves literal arguments and prompt text and blocks unsafe resumes', {
  skip: process.platform !== 'win32'
}, () => {
  const output = execFileSync('powershell.exe', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass',
    '-File', fileURLToPath(new URL('./viewer-session.test.ps1', import.meta.url))],
  { encoding: 'utf8', timeout: 30_000, windowsHide: true });
  assert.match(output, /Viewer session tests passed/);
});

test('workbench loads saved runs, renders Markdown and checks composer state without sending', {
  skip: process.platform !== 'win32'
}, () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-workbench-test-'));
  try {
    for (const [name, status] of [['history', 'process_completed'], ['complete', 'process_completed'], ['active', 'running'], ['failed', 'agent_failed']]) {
      const dir = path.join(root, name);
      fs.mkdirSync(dir);
      fs.writeFileSync(path.join(dir, 'manifest.json'), JSON.stringify({
        runId: name, status, conversationId: `fixture-${name === 'history' ? 'complete' : name}`, cwd: root,
        startedAt: name === 'history' ? '2026-01-01T00:00:00Z' : '2026-01-02T00:00:00Z',
        priorRunDir: name === 'complete' ? path.join(root,'history') : null,
        runDir: dir, command: 'agy', pid: status === 'running' ? process.pid : null
      }));
      fs.writeFileSync(path.join(dir, 'prompt.txt'), `Review ${name} task`);
      fs.writeFileSync(path.join(dir, 'events.ndjson'), JSON.stringify({
        event: 'step_update', step_update: { step_index: 1, step_type: 'agent_response',
          text_delta: '# Ready\n\n**Result** with `code`.\n', state: 'DONE' }
      }) + '\n');
      fs.writeFileSync(path.join(dir, 'stderr.log'), '');
    }
    const output = execFileSync('powershell.exe', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass',
      '-File', fileURLToPath(new URL('./viewer-cards.test.ps1', import.meta.url)),
      '-RunDir', path.join(root, 'complete')],
    { encoding: 'utf8', timeout: 30_000, windowsHide: true });
    assert.match(output, /SmokeTest OK/);
    assert.match(output, /Card contents passed/);
    // Smoke/UI checks must not start an agent or write a submitted prompt.
    assert.deepEqual(fs.readdirSync(root).sort(), ['active', 'complete', 'failed', 'history']);
    assert.deepEqual(fs.readdirSync(path.join(root, 'complete')).sort(),
      ['events.ndjson', 'manifest.json', 'prompt.txt', 'stderr.log']);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
