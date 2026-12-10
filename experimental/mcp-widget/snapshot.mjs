import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

// Optional live-test scope: only direct run folders under one configured root.
export function createLatestReader(directory) {
  const root = fs.realpathSync(directory);
  return () => {
    const candidates = fs.readdirSync(root, { withFileTypes: true })
      .filter(entry => entry.isDirectory() && !entry.name.startsWith('.'))
      .map(entry => path.join(root, entry.name))
      .filter(dir => fs.realpathSync(dir) === dir && fs.existsSync(path.join(dir, 'manifest.json')))
      .sort((a, b) => fs.statSync(b).birthtimeMs - fs.statSync(a).birthtimeMs);
    if (candidates.length) return createReader(candidates[0])();
    return { runId: 'Waiting for live test', status: 'waiting', cards: [], warnings: 0, revision: 'waiting', readAt: new Date().toISOString() };
  };
}

// One explicitly configured run. No client-supplied paths, commands or writes.
export function createReader(directory) {
  const root = fs.realpathSync(directory);
  function read(name, limit) {
    const target = path.join(root, name);
    if (fs.realpathSync(target) !== target) throw new Error(`Refusing linked ${name}`);
    const size = fs.statSync(target).size;
    if (size > limit) throw new Error(`${name} exceeds the prototype size limit`);
    return fs.readFileSync(target, 'utf8');
  }
  return () => {
    const manifest = JSON.parse(read('manifest.json', 1024 * 1024));
    const prompt = read('prompt.txt', 1024 * 1024);
    const raw = read('events.ndjson', 8 * 1024 * 1024);
    const cards = [{ id: 'prompt', kind: 'user', title: 'Coordinator', text: prompt }];
    const byId = new Map(); let warnings = 0;
    const lines = raw.split('\n');
    lines.forEach((line, index) => {
      if (!line.trim()) return;
      let event;
      try { event = JSON.parse(line); } catch { if (index !== lines.length - 1) warnings++; return; }
      const step = event.step_update;
      if (event.event !== 'step_update' || !step) return;
      if (step.step_type === 'agent_response') {
        const id = `response:${step.step_index ?? index}`;
        let card = byId.get(id);
        if (!card) { card = { id, kind: 'agent', title: 'AGY', text: '' }; byId.set(id, card); cards.push(card); }
        card.text += step.text_delta || '';
      } else if (step.step_type === 'tool') {
        const id = `tool:${step.step_index ?? index}`;
        let card = byId.get(id);
        if (!card) { card = { id, kind: 'tool', history: [] }; byId.set(id, card); cards.push(card); }
        const info = step.tool_info || {};
        card.title = info.name || step.tool_name || card.title || 'Tool';
        card.state = step.state;
        card.history.push(step);
        card.parameters = info.parameters ?? card.parameters;
        card.output = info.output ?? card.output;
        card.error = info.error ?? card.error;
      }
    });
    const data = { runId: manifest.runId, conversationId: manifest.conversationId, status: manifest.status,
      startedAt: manifest.startedAt, endedAt: manifest.endedAt, cards, warnings };
    // Do not expose manifest controlToken, command, environment, or arbitrary files.
    return { ...data, revision: crypto.createHash('sha256').update(JSON.stringify(data)).digest('hex'), readAt: new Date().toISOString() };
  };
}
