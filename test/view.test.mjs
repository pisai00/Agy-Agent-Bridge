import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { execFileSync } from 'node:child_process';

test('generated viewer executes and retains expandable tool details', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-view-test-'));
  try {
    fs.writeFileSync(path.join(dir, 'manifest.json'), JSON.stringify({ runId: 'test', status: 'process_completed' }));
    const prompt = 'Literal </script> & 中文';
    fs.writeFileSync(path.join(dir, 'prompt.txt'), prompt);
    const events = [
      { event: 'step_update', step_update: { step_index: 1, step_type: 'agent_response', text_delta: 'Hello' } },
      { event: 'step_update', step_update: { step_index: 1, step_type: 'agent_response', text_delta: ' world' } },
      { event: 'step_update', step_update: { step_type: 'tool', state: 'DONE', tool_info: { name: 'read', output: 'contents' } } },
      { event: 'result', result: { status: 'SUCCESS' } }
    ];
    fs.writeFileSync(path.join(dir, 'events.ndjson'), events.map(e => JSON.stringify(e)).join('\n'));
    execFileSync(process.execPath, [new URL('../bin/agy-bridge.mjs', import.meta.url).pathname.replace(/^\/(?=[A-Za-z]:)/, ''), 'view', '--html', '--run-dir', dir]);
    const html = fs.readFileSync(path.join(dir, 'transcript.html'), 'utf8');
    class Element {
      constructor(tag) { this.tag = tag; this.children = []; this.dataset = {}; this.style = {}; this.textContent = ''; }
      append(...nodes) {
        for (const node of nodes) {
          if (node.parent) node.parent.children = node.parent.children.filter(n => n !== node);
          node.parent = this;
          this.children.push(node);
        }
      }
      replaceChildren(...nodes) { this.children = []; this.append(...nodes); }
      get firstChild() { return this.children[0]; }
      get lastChild() { return this.children.at(-1); }
    }
    const nodes = Object.fromEntries(['title', 'meta', 'thread', 'toggle'].map(id => [id, new Element('div')]));
    const document = { createElement: tag => new Element(tag), getElementById: id => nodes[id], querySelectorAll: () => nodes.thread.children.filter(n => n.dataset.tool) };
    vm.runInNewContext(html.match(/<script>([\s\S]*?)<\/script>/)[1], { document });
    assert.equal(nodes.thread.children[0].lastChild.textContent, prompt);
    assert.equal(nodes.thread.children[1].lastChild.textContent, 'Hello world');
    const tool = nodes.thread.children[2];
    assert.equal(tool.firstChild.textContent, 'Tool · DONE');
    assert.equal(tool.lastChild.tag, 'details');
    assert.equal(tool.lastChild.firstChild.tag, 'summary');
    assert.match(tool.lastChild.lastChild.textContent, /contents/);
    nodes.toggle.onclick();
    assert.equal(tool.style.display, 'none');
    nodes.toggle.onclick();
    assert.equal(tool.style.display, '');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
