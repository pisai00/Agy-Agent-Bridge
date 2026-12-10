import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { createReader } from './snapshot.mjs';
import { parseDiff } from './diff.mjs';

test('unified diff keeps line numbers, literal code, renames, binary and untracked entries',()=>{
  const files=parseDiff('diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -3,2 +3,2 @@\n keep\n-old\n+<script>literal</script>\ndiff --git a/old b/new\nsimilarity index 100%\nrename from old\nrename to new\ndiff --git a/pic b/pic\nBinary files a/pic and b/pic differ\n',['?? notes.txt']);
  assert.equal(files.length,4);assert.equal(files[0].added,1);assert.equal(files[0].removed,1);
  assert.deepEqual(files[0].lines.at(-1),{kind:'add',newLine:4,text:'<script>literal</script>'});
  assert.equal(files[1].name,'new');assert.equal(files[1].kind,'Renamed');
  assert.match(files[2].lines[0].text,/Binary/);assert.equal(files[3].kind,'Untracked');
  const deleted=parseDiff('diff --git a/a b/a\ndeleted file mode 100644\n--- a/a\n+++ /dev/null\n@@ -1 +0,0 @@\n-gone\n');
  assert.equal(deleted[0].kind,'Deleted');assert.equal(deleted[0].removed,1);
  const unicode=parseDiff('diff --git "a/\\344\\270\\255" "b/\\344\\270\\255"\n--- "a/\\344\\270\\255"\n+++ "b/\\344\\270\\255"\n@@ -0,0 +1 @@\n+hi\n');
  assert.equal(unicode[0].name,'中');assert.deepEqual(parseDiff('',[]),[]);
});

test('read-only widget MCP handshake, resource, tool merging and refresh', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-widget-'));
  let client;
  try {
    fs.writeFileSync(path.join(root, 'manifest.json'), JSON.stringify({ runId: 'test', conversationId: 'conversation', status: 'running', controlToken: 'SECRET-NOT-EXPOSED' }));
    fs.writeFileSync(path.join(root, 'prompt.txt'), 'Literal <script>alert(1)</script> 中文');
    const events = path.join(root, 'events.ndjson');
    const write = step => fs.appendFileSync(events, JSON.stringify({ event: 'step_update', step_update: step }) + '\n');
    write({ step_type: 'tool', step_index: 1, state: 'ACTIVE', tool_info: { name: 'run_command', parameters: { command: 'echo example' } } });
    write({ step_type: 'tool', step_index: 1, state: 'DONE', tool_info: { name: 'run_command', output: 'example' } });
    const reader = createReader(root);
    assert.equal(reader().cards.length, 2);
    assert.equal(reader().cards[1].history.length, 2);
    assert.ok(!JSON.stringify(reader()).includes('SECRET-NOT-EXPOSED'));
    client = new Client({ name: 'widget-test', version: '1.0' });
    await client.connect(new StdioClientTransport({ command: process.execPath, args: [fileURLToPath(new URL('./server.mjs', import.meta.url)), '--run-dir', root], stderr: 'pipe' }));
    const { tools } = await client.listTools();
    assert.equal(tools.length, 5);
    assert.ok(tools.filter(tool => tool.name.includes('transcript')).every(tool => tool.annotations.readOnlyHint));
    assert.ok(tools.filter(tool => tool.name.endsWith('_task')).every(tool => tool._meta.ui.visibility.includes('app')));
    assert.equal(tools[0]._meta.ui.resourceUri, 'ui://agy-bridge/task-panel-v7.html');
    const resource = await client.readResource({ uri: tools[0]._meta.ui.resourceUri });
    assert.equal(resource.contents[0].mimeType, 'text/html;profile=mcp-app');
    assert.ok(resource.contents[0].text.includes('Auto refresh'));
    const first = await client.callTool({ name: 'show_agy_transcript', arguments: {} });
    assert.equal(first.structuredContent.cards[1].state, 'DONE');
    write({ step_type: 'agent_response', step_index: 2, text_delta: 'Updated 中文' });
    const next = await client.callTool({ name: 'refresh_agy_transcript', arguments: {} });
    assert.notEqual(next.structuredContent.revision, first.structuredContent.revision);
    assert.equal(next.structuredContent.cards[2].text, 'Updated 中文');
    fs.appendFileSync(events, '{"partial":');
    assert.equal(reader().warnings, 0);
    assert.equal(reader().cards.length, 3);
    const unknown = await client.callTool({ name: 'execute_command', arguments: {} });
    assert.equal(unknown.isError, true);
    const stale = await client.callTool({ name:'resume_agy_task', arguments:{runId:'wrong',text:'test',requestId:'00000000-0000-4000-8000-000000000001'} });
    assert.equal(stale.isError,true);
    const stopped = await client.callTool({ name:'cancel_agy_task', arguments:{runId:'test'} });
    assert.equal(stopped.isError,true);
  } finally {
    if (client) await client.close();
    // root is a freshly created test-only directory within the OS temp folder.
    assert.ok(path.resolve(root).startsWith(path.resolve(os.tmpdir()) + path.sep));
    fs.rmSync(root, { recursive: true, force: true });
  }
});

import { EventEmitter } from 'node:events';
import { createController } from './controller.mjs';

test('controller preserves exact prompt, rejects stale/double submissions, follows history and cancels only current run', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(),'agy-controls-'));
  let launched, launches=0, cancellations=0;
  const writeRun=(dir,m)=>{
    fs.mkdirSync(dir,{recursive:true});
    fs.writeFileSync(path.join(dir,'manifest.json'),JSON.stringify(m));
    fs.writeFileSync(path.join(dir,'prompt.txt'),'original');
    fs.writeFileSync(path.join(dir,'events.ndjson'),'');
  };
  try {
    const first=path.join(root,'first');
    const base={runId:'first',status:'process_completed',conversationId:'test-conversation',cwd:root,command:'agy',stateDir:path.join(root,'state')};
    writeRun(first,base);
    const controller=createController('--runs-root',root,{
      alive:()=>true,
      spawn:(_exe,args,options)=>{
        launches++;
        assert.equal(options.shell,false); assert.equal(options.windowsHide,true);
        assert.ok(args.includes('--no-window')); assert.ok(!args.includes('--force'));
        const prompt=fs.readFileSync(args[args.indexOf('--prompt-file')+1],'utf8');
        assert.equal(prompt,'  literal "quotes" $()\n中文\n');
        launched=args[args.indexOf('--run-dir')+1];
        const child=new EventEmitter(); child.unref=()=>{};
        queueMicrotask(()=>child.emit('spawn'));
        return child;
      },
      invoke:async(_exe,args)=>{cancellations++;assert.deepEqual(args.slice(-2),['--run-dir',launched]);}
    });
    assert.equal(controller.snapshot().controls.canResume,true);
    await assert.rejects(controller.resume({runId:'stale',text:'test',requestId:'x'}),/changed/);
    const input={runId:'first',text:'  literal "quotes" $()\n中文\n',requestId:'request-1'};
    const pending=await controller.resume(input);
    assert.equal(pending.status,'launching');
    await controller.resume(input);
    assert.equal(launches,1);
    await assert.rejects(controller.resume({...input,requestId:'request-2'}),/completed/);
    writeRun(launched,{...base,runId:'second',status:'running',controllerPid:123,supportsCancel:true,priorRunDir:first});
    const active=controller.snapshot();
    assert.equal(active.runId,'second');
    assert.equal(active.cards.length,2);
    assert.equal(active.controls.canCancel,true);
    await assert.rejects(controller.cancel({runId:'first'}),/changed/);
    await controller.cancel({runId:'second'});
    await controller.cancel({runId:'second'});
    assert.equal(cancellations,1);
    assert.equal(controller.snapshot().controls.cancelling,true);
    writeRun(launched,{...base,runId:'second',status:'cancelled',priorRunDir:first});
    assert.equal(controller.snapshot().controls.canResume,false);
    assert.equal(controller.snapshot().controls.canCancel,false);
  } finally {
    assert.ok(path.resolve(root).startsWith(path.resolve(os.tmpdir())+path.sep));
    fs.rmSync(root,{recursive:true,force:true});
  }
});

test('launch failures unlock composer and retain message evidence; dead controllers cannot cancel', async()=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'agy-launch-fail-'));
  try {
    const m={runId:'test',status:'process_completed',conversationId:'c',cwd:root};
    fs.writeFileSync(path.join(root,'manifest.json'),JSON.stringify(m));
    fs.writeFileSync(path.join(root,'prompt.txt'),'hello');fs.writeFileSync(path.join(root,'events.ndjson'),'');
    const controller=createController('--run-dir',root,{alive:()=>false,spawn:()=>{throw new Error('launch failed');}});
    await assert.rejects(controller.resume({runId:'test',text:'keep me',requestId:'one'}),/launch failed/);
    assert.equal(controller.snapshot().controls.canResume,true);
    assert.match(controller.snapshot().controls.error,/launch failed/);
    fs.writeFileSync(path.join(root,'manifest.json'),JSON.stringify({...m,status:'running',supportsCancel:true,controllerPid:1}));
    assert.equal(controller.snapshot().status,'interrupted');
    await assert.rejects(controller.cancel({runId:'test'}),/active cancellable/);
  } finally {
    assert.ok(path.resolve(root).startsWith(path.resolve(os.tmpdir())+path.sep));
    fs.rmSync(root,{recursive:true,force:true});
  }
});

