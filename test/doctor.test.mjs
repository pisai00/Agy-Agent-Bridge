import test from 'node:test';
import assert from 'node:assert/strict';
import { doctor } from '../bin/doctor.mjs';

test('missing CLI is reported without inferring logout or attempting a live request', async () => {
  const report = await doctor({ values: { '--agy': 'agy-bridge-nonexistent-test-executable', '--live': true } });
  assert.equal(report.ok, false);
  assert.equal(report.checks.find(c => c.name === 'agy').status, 'fail');
  assert.equal(report.checks.find(c => c.name === 'liveExecution').status, 'info');
  assert.equal(report.evidenceDir, null);
});

test('a different executable is not accepted merely because help exits successfully', async () => {
  const report = await doctor({ values: { '--agy': process.execPath } });
  assert.equal(report.ok, false);
  assert.equal(report.checks.find(c => c.name === 'agy').status, 'fail');
  assert.equal(report.evidenceDir, null);
});
