import fs from 'node:fs/promises';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { registerAppTool, registerAppResource, RESOURCE_MIME_TYPE } from '@modelcontextprotocol/ext-apps/server';
import { z } from 'zod';
import { createController } from './controller.mjs';

const args = process.argv.slice(2);
if (args.length !== 2 || !['--run-dir', '--runs-root'].includes(args[0])) throw new Error('Usage: node server.mjs --run-dir <existing-run> | --runs-root <dedicated-runs-folder>');
const controller = createController(args[0], args[1]);
const server = new McpServer({ name: 'agy-transcript-experiment', version: '0.1.0' });
const uri = 'ui://agy-bridge/task-panel-v7.html';
const annotations = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false };
const result = (snapshot = controller.snapshot()) => {
  return { content: [{ type: 'text', text: `AGY run ${snapshot.runId}: ${snapshot.status}. ${snapshot.cards.length} transcript cards.` }], structuredContent: snapshot };
};
registerAppTool(server, 'show_agy_transcript', {
  title: 'Show AGY task', description: 'Open the AGY task panel for the configured run. Viewing is read-only; the panel offers explicit resume and cancellation actions.',
  inputSchema: {}, annotations, _meta: { ui: { resourceUri: uri } }
}, async () => result());
const action = fn => async input => {
  try { return result(await fn(input)); }
  catch (e) { return { isError: true, content: [{type:'text',text:e.message}] }; }
};
registerAppTool(server, 'read_agy_diff', {
  title:'Read AGY worktree diff', description:'Read tracked changes against the isolated task base and list untracked files. Does not apply, commit or clean changes.',
  inputSchema:{runId:z.string()}, annotations, _meta:{ui:{visibility:['app']}}
}, async input => {
  try { const data=controller.diff(input); return {content:[{type:'text',text:'Worktree diff snapshot'}],structuredContent:data}; }
  catch(e) { return {isError:true,content:[{type:'text',text:e.message}]}; }
});
registerAppTool(server, 'resume_agy_task', {
  title: 'Continue AGY conversation', description: 'Send the exact entered message to AGY in a new CLI turn, preserving workspace and conversation. Only completed inactive runs can resume.',
  inputSchema: { runId: z.string(), text: z.string().min(1).max(1048576), requestId: z.string().uuid() },
  annotations: { readOnlyHint:false, destructiveHint:false, idempotentHint:false, openWorldHint:true },
  _meta: {ui:{visibility:['app']}}
}, action(controller.resume));
registerAppTool(server, 'cancel_agy_task', {
  title: 'Cancel AGY task', description: 'Ask the selected bridge controller to stop its local process. Remote termination is not verified. Logs are retained.',
  inputSchema: { runId:z.string() },
  annotations: { readOnlyHint:false, destructiveHint:true, idempotentHint:true, openWorldHint:false },
  _meta: {ui:{visibility:['app']}}
}, action(controller.cancel));
registerAppTool(server, 'refresh_agy_transcript', {
  title: 'Refresh AGY transcript', description: 'Read the current snapshot of the configured AGY run. No side effects.',
  inputSchema: {}, annotations, _meta: { ui: { visibility: ['app'] } }
}, async () => result());
registerAppResource(server, uri, uri, { mimeType: RESOURCE_MIME_TYPE }, async () => ({
  contents: [{ uri, mimeType: RESOURCE_MIME_TYPE, text: await fs.readFile(new URL('./dist/widget.html', import.meta.url), 'utf8'),
    _meta: { ui: { csp: { connectDomains: [], resourceDomains: [] }, prefersBorder: true } } }]
}));
await server.connect(new StdioServerTransport());
