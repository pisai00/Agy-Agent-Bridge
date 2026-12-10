import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
// Shared with the bundled MCP launcher. No data is written into the plugin cache.
const root = path.resolve(process.env.AGY_BRIDGE_RUNS_ROOT || path.join(os.homedir(), '.agy-bridge', 'plugin-runs'));
const args = process.argv.slice(2);
if (['run','resume'].includes(args[0])) {
  if (!args.includes('--run-dir')) {
    fs.mkdirSync(root,{recursive:true});
    process.argv.push('--run-dir',path.join(root,`${Date.now()}-${crypto.randomUUID()}`));
  }
  if (!args.includes('--no-window')) process.argv.push('--no-window');
}
await import('../bin/agy-bridge.mjs');
