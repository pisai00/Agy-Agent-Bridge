import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
const root = path.resolve(process.env.AGY_BRIDGE_RUNS_ROOT || path.join(os.homedir(), '.agy-bridge', 'plugin-runs'));
fs.mkdirSync(root,{recursive:true});
process.argv = [process.execPath,process.argv[1],'--runs-root',root];
await import('../experimental/mcp-widget/server.mjs');
