import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const bridge = fileURLToPath(new URL('./agy-bridge.mjs', import.meta.url));

export async function doctor(flags) {
  const checks = [];
  const add = (name, status, detail) => checks.push({ name, status, detail });
  add('node', Number(process.versions.node.split('.')[0]) >= 20 ? 'pass' : 'fail', process.version);
  for (const name of ['agy-bridge.mjs', 'viewer.ps1', 'markdown.ps1']) {
    add(name, fs.existsSync(new URL(name, import.meta.url)) ? 'pass' : 'fail', 'Bundled runtime file');
  }
  const requestedAgy = flags.values['--agy'] || 'agy';
  const agy = /[\\/]/.test(requestedAgy) ? path.resolve(requestedAgy) : requestedAgy;
  const probe = spawnSync(agy, ['--help'], { encoding: 'utf8', timeout: 15_000, windowsHide: true, shell: false, maxBuffer: 1024 * 1024 });
  const compatible = !probe.error && probe.status === 0 && /--output-format/.test(probe.stdout + probe.stderr) && /--conversation/.test(probe.stdout + probe.stderr);
  add('agy', compatible ? 'pass' : 'fail', probe.error?.code || (compatible ? 'CLI exposes the required flags; this does not verify login.' : `CLI unavailable or incompatible (exit code ${probe.status}).`));
  if (process.platform === 'win32') {
    const ps = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
    const wpf = spawnSync(ps, ['-NoProfile', '-STA', '-Command', 'Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase; [void][System.Windows.Controls.RichTextBox]::new()'], { encoding: 'utf8', timeout: 15_000, windowsHide: true, shell: false });
    add('nativeViewer', !wpf.error && wpf.status === 0 ? 'pass' : 'warning', !wpf.error && wpf.status === 0 ? 'WPF available; desktop window visibility is not verified.' : 'WPF unavailable in this environment. Use --no-window and view --html.');
  } else add('nativeViewer', 'info', 'Native viewer is Windows-only; HTML export is available.');

  let evidenceDir = null;
  if (flags.values['--live'] && checks.find(c => c.name === 'agy').status === 'pass') {
    evidenceDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-doctor-'));
    const runDir = path.join(evidenceDir, 'run');
    const live = spawnSync(process.execPath, [bridge, 'run', '--cwd', evidenceDir, '--run-dir', runDir,
      '--state-dir', path.join(evidenceDir, 'state'), '--agy', agy, '--no-window', '--timeout', '45s', '--print-timeout', '30s',
      '--prompt', 'This is a connectivity diagnostic. Do not use tools or read or modify files. Reply exactly: AGY_BRIDGE_DOCTOR_OK'],
    { encoding: 'utf8', timeout: 55_000, windowsHide: true, shell: false, maxBuffer: 4 * 1024 * 1024 });
    let manifest;
    try { manifest = JSON.parse(fs.readFileSync(path.join(runDir, 'manifest.json'), 'utf8')); } catch {}
    const verified = live.status === 0 && manifest?.status === 'process_completed' && manifest?.result?.response?.trim() === 'AGY_BRIDGE_DOCTOR_OK';
    add('liveExecution', verified ? 'pass' : 'fail', verified ? 'Authenticated AGY round trip verified.' : 'Live execution could not be verified. Inspect local evidence; credential access, network, quota, or execution restrictions may be responsible. This does not prove the user is logged out.');
  } else add('liveExecution', 'info', 'Not verified. Run doctor --live in the intended local user environment; it makes a real request and may consume quota.');
  return { ok: checks.every(c => c.status !== 'fail'), checks, evidenceDir,
    nextSteps: checks.some(c => c.name === 'agy' && c.status === 'fail')
      ? ['Install or locate the intended AGY CLI using its verified publisher instructions, then retry with --agy <executable>.']
      : flags.values['--live'] ? [] : ['Run doctor --live to verify an actual AGY response.', 'From a source checkout, run setup --skills-dir <host-skill-directory> to install or update the bridge and skills.'] };
}
