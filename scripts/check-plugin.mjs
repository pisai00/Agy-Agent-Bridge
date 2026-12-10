import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { Client } from '../experimental/mcp-widget/node_modules/@modelcontextprotocol/sdk/dist/esm/client/index.js';
import { StdioClientTransport } from '../experimental/mcp-widget/node_modules/@modelcontextprotocol/sdk/dist/esm/client/stdio.js';
import { fileURLToPath } from 'node:url';
const root=fileURLToPath(new URL('../',import.meta.url));
const sandbox=fs.mkdtempSync(path.join(os.tmpdir(),'agy-plugin-smoke-'));
const installed=path.join(sandbox,'installed plugin');
fs.cpSync(path.join(root,'plugins','agy-bridge'),installed,{recursive:true});
const env={...process.env,AGY_BRIDGE_RUNS_ROOT:path.join(sandbox,'runs')};
let client;
try {
 assert.match(execFileSync(process.execPath,[path.join(installed,'skills/agy-coordinator/scripts/agy-bridge.mjs'),'help'],{encoding:'utf8',env}),/AGY Bridge/);
 client=new Client({name:'plugin-smoke',version:'1'});
 await client.connect(new StdioClientTransport({command:process.execPath,args:[path.join(installed,'scripts/mcp.mjs')],env,stderr:'pipe'}));
 const listed=await client.listTools();assert.equal(listed.tools.length,5);
 const show=await client.callTool({name:'show_agy_transcript',arguments:{}});
 assert.equal(show.isError,undefined);assert.equal(show.structuredContent.status,'waiting');
 const ui=await client.readResource({uri:listed.tools[0]._meta.ui.resourceUri});
 assert.ok(ui.contents[0].text.includes('--panel-height'));
 assert.ok(!fs.existsSync(path.join(installed,'node_modules')));
 assert.ok(fs.existsSync(path.join(sandbox,'runs')));
 console.log('PASS: relocated package CLI, skill launcher, bundled MCP handshake, five tools, empty run folder and adaptive widget resource; no npm install or AGY request.');
} finally {
 if(client)await client.close();
 assert.ok(path.resolve(sandbox).startsWith(path.resolve(os.tmpdir())+path.sep));fs.rmSync(sandbox,{recursive:true,force:true});
}
