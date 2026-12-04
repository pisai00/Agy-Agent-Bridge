import test from 'node:test';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('native Markdown renders WPF blocks and handles streaming input', { skip: process.platform !== 'win32' }, () => {
  execFileSync('powershell.exe', [
    '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File',
    fileURLToPath(new URL('./markdown.test.ps1', import.meta.url))
  ], { timeout: 30_000, windowsHide: true, stdio: 'pipe' });
});
