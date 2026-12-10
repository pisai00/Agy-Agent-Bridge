import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import { build } from '../experimental/mcp-widget/node_modules/esbuild/lib/main.js';
const root = fileURLToPath(new URL('../',import.meta.url));
const target = path.join(root,'plugins','agy-bridge');
const widget = path.join(root,'experimental','mcp-widget');
// Rebuild only this generated package; never copy run records or local settings.
if (path.dirname(target)!==path.join(root,'plugins') || path.basename(target)!=='agy-bridge') throw new Error('Unexpected output path');
fs.rmSync(target,{recursive:true,force:true});
fs.mkdirSync(target,{recursive:true});
const write=(name,value)=>{const file=path.join(target,name);fs.mkdirSync(path.dirname(file),{recursive:true});fs.writeFileSync(file,typeof value==='string'?value:JSON.stringify(value,null,2)+'\n');};
const copy=(from,to=from)=>{fs.mkdirSync(path.dirname(path.join(target,to)),{recursive:true});fs.copyFileSync(path.join(root,from),path.join(target,to));};
execFileSync(process.execPath,[path.join(widget,'build.mjs')],{stdio:'inherit'});
const bundled = await build({entryPoints:[path.join(widget,'server.mjs')],bundle:true,platform:'node',format:'esm',target:'node20',write:false,metafile:true,banner:{js:"import { createRequire as bundleCreateRequire } from 'node:module'; const require = bundleCreateRequire(import.meta.url);"}});
write('experimental/mcp-widget/server.mjs',bundled.outputFiles[0].text);
copy('experimental/mcp-widget/dist/widget.html');
for(const name of ['agy-bridge.mjs','worktree.mjs','doctor.mjs','setup.mjs','markdown.ps1','viewer.ps1','viewer-session.ps1','viewer-stream.ps1','viewer-workbench.ps1']) copy(`bin/${name}`);
for(const name of ['README.md','LICENSE','package.json','docs/commands.md','docs/marketplace.md']) copy(name);
copy('plugin-src/bridge.mjs','scripts/bridge.mjs');copy('plugin-src/mcp.mjs','scripts/mcp.mjs');
for(const name of ['agy-setup','agy-coordinator']) {
  fs.cpSync(path.join(root,'skills',name),path.join(target,'skills',name),{recursive:true});
  write(`skills/${name}/scripts/agy-bridge.mjs`,"await import('../../../scripts/bridge.mjs');\n");
}
const common={name:'agy-bridge',version:'0.3.0',description:'Delegate to Antigravity CLI, follow task activity, resume conversations and cancel local runs.',author:{name:'pisai00',url:'https://github.com/pisai00'},repository:'https://github.com/pisai00/Agy-Agent-Bridge',license:'MIT'};
const presentation={displayName:'AGY Bridge',shortDescription:'Run AGY tasks with a live task panel',developerName:'pisai00',category:'Developer tools',defaultPrompt:['Set up AGY Bridge and check my local prerequisites.']};
write('plugin.json',{$schema:'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',...common,extensions:{'com.openai':{requires_local_executor:true,onboardingSkill:'./skills/agy-setup/SKILL.md',interface:presentation}}});
write('.codex-plugin/plugin.json',{...common,skills:'./skills/',mcpServers:'./.mcp.json',requires_local_executor:true,onboardingSkill:'./skills/agy-setup/SKILL.md',interface:presentation});
const launch={command:'node',args:['${PLUGIN_ROOT}/scripts/mcp.mjs'],cwd:'${PLUGIN_ROOT}'};
write('mcp.json',{$schema:'https://agent-plugins.org/schemas/1.0.0/mcp.schema.json',mcpServers:{'agy-bridge':{type:'stdio',...launch}}});
write('.mcp.json',{mcpServers:{'agy-bridge':launch}});
// Retain upstream license notices for bundled dependencies (build-time tooling excluded).
const packages = new Set();
for(const input of Object.keys(bundled.metafile.inputs)) {
  let dir=path.dirname(path.resolve(input));
  while(dir!==path.dirname(dir)) {
    if(fs.existsSync(path.join(dir,'package.json'))){if(dir.includes('node_modules'))packages.add(dir);break;}
    dir=path.dirname(dir);
  }
}
let notices='Third-party packages bundled in the MCP server\n';
for(const dir of [...packages].sort()){
 const pkg=JSON.parse(fs.readFileSync(path.join(dir,'package.json'),'utf8'));
 notices+=`\n## ${pkg.name} ${pkg.version} (${pkg.license || 'see package'})\n`;
 for(const name of fs.readdirSync(dir).filter(n=>/^(licen[cs]e|copying|notice)(\.|$)/i.test(n))) if(fs.statSync(path.join(dir,name)).isFile()) notices+=fs.readFileSync(path.join(dir,name),'utf8')+'\n';
}
write('THIRD_PARTY_NOTICES.txt',notices);
console.log(`Built ${target}`);
