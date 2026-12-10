import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { setup } from '../bin/setup.mjs';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SYMLINK_DIR_TYPE = process.platform === 'win32' ? 'junction' : 'dir';

function withTempDir(fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-setup-test-'));
  return Promise.resolve()
    .then(() => fn(dir))
    .finally(() => {
      fs.rmSync(dir, { recursive: true, force: true });
    });
}

function sha256(filePath) {
  return crypto.createHash('sha256').update(fs.readFileSync(filePath)).digest('hex');
}

function expectedSkillNames() {
  return ['agy-coordinator', 'agy-setup'].filter((name) =>
    fs.existsSync(path.join(REPO_ROOT, 'skills', name, 'SKILL.md')),
  );
}

test('installs standalone runtime, docs, bundled/host skills with launchers, and runs help from outside repo', async () => {
  await withTempDir(async (tmp) => {
    const installDir = path.join(tmp, 'runtime-install');
    const skillsDir = path.join(tmp, 'host-skills');
    const outsideCwd = path.join(tmp, 'outside-cwd');
    fs.mkdirSync(outsideCwd, { recursive: true });

    const result = await setup({
      values: {
        '--install-dir': installDir,
        '--skills-dir': skillsDir,
      },
    });

    assert.equal(result.installDir, path.resolve(installDir));
    assert.equal(result.skillsDir, path.resolve(skillsDir));
    assert.deepEqual(result.command, [process.execPath, path.join(installDir, 'bin', 'agy-bridge.mjs')]);
    assert.ok(result.changedFiles > 0);

    const expectedBins = fs.readdirSync(path.join(REPO_ROOT, 'bin'))
      .filter((name) => name.endsWith('.mjs') || name.endsWith('.ps1'));
    for (const file of expectedBins) {
      assert.equal(
        sha256(path.join(installDir, 'bin', file)),
        sha256(path.join(REPO_ROOT, 'bin', file)),
        `bin/${file} should match source`,
      );
    }

    for (const rel of ['package.json', path.join('docs', 'commands.md'), 'README.md', 'LICENSE']) {
      assert.equal(
        sha256(path.join(installDir, rel)),
        sha256(path.join(REPO_ROOT, rel)),
        `${rel} should match source`,
      );
    }

    const skills = expectedSkillNames();
    assert.deepEqual(result.bundledSkillPaths, skills.map((s) => path.join(installDir, 'skills', s)));
    assert.deepEqual(result.skillPaths, skills.map((s) => path.join(skillsDir, s)));

    for (const skillName of skills) {
      const srcSkill = path.join(REPO_ROOT, 'skills', skillName, 'SKILL.md');
      assert.equal(sha256(path.join(installDir, 'skills', skillName, 'SKILL.md')), sha256(srcSkill));
      assert.equal(sha256(path.join(skillsDir, skillName, 'SKILL.md')), sha256(srcSkill));
      const referenceNames = fs.readdirSync(path.join(REPO_ROOT, 'skills', skillName, 'references'));
      for (const skillRoot of [path.join(installDir, 'skills', skillName), path.join(skillsDir, skillName)]) {
        for (const reference of referenceNames) {
          assert.equal(sha256(path.join(skillRoot, 'references', reference)),
            sha256(path.join(REPO_ROOT, 'skills', skillName, 'references', reference)));
        }
        // Relative reference links must resolve from the installed skill itself.
        const text = fs.readFileSync(path.join(skillRoot, 'SKILL.md'), 'utf8');
        for (const match of text.matchAll(/\]\((references\/[^)]+)\)/g)) {
          assert.ok(fs.statSync(path.join(skillRoot, match[1])).isFile());
        }
      }

      for (const launcher of [
        path.join(installDir, 'skills', skillName, 'scripts', 'agy-bridge.mjs'),
        path.join(skillsDir, skillName, 'scripts', 'agy-bridge.mjs'),
      ]) {
        assert.ok(fs.existsSync(launcher), `Missing launcher ${launcher}`);
        const helpOut = execFileSync(process.execPath, [launcher, 'help'], {
          cwd: outsideCwd,
          encoding: 'utf8',
        });
        assert.match(helpOut, /AGY Bridge/);
      }
    }

    const directHelp = execFileSync(result.command[0], [result.command[1], 'help'], {
      cwd: outsideCwd,
      encoding: 'utf8',
    });
    assert.match(directHelp, /AGY Bridge/);

    // Verify source root derives from import.meta.url even when cwd is outside repo.
    const setupModuleUrl = pathToFileURL(path.join(REPO_ROOT, 'bin', 'setup.mjs')).href;
    const cwdInstall = path.join(tmp, 'cwd-independent-install');
    const out = execFileSync(
      process.execPath,
      [
        '--input-type=module',
        '-e',
        `import { setup } from ${JSON.stringify(setupModuleUrl)}; const r = await setup({ values: { '--install-dir': ${JSON.stringify(cwdInstall)} } }); console.log(JSON.stringify(r));`,
      ],
      { cwd: outsideCwd, encoding: 'utf8' },
    );
    const parsed = JSON.parse(out);
    assert.equal(parsed.skillsDir, null);
    assert.deepEqual(parsed.skillPaths, []);
    assert.ok(fs.existsSync(path.join(cwdInstall, 'skills', 'agy-coordinator', 'scripts', 'agy-bridge.mjs')));
  });
});

test('second run is idempotent with zero changes and preserves unrelated files and other skills', async () => {
  await withTempDir(async (tmp) => {
    const installDir = path.join(tmp, 'install');
    const skillsDir = path.join(tmp, 'skills');

    const first = await setup({ values: { '--install-dir': installDir, '--skills-dir': skillsDir } });
    assert.ok(first.changedFiles > 0);

    const unrelatedInstallFile = path.join(installDir, 'custom-note.txt');
    fs.writeFileSync(unrelatedInstallFile, 'keep me', 'utf8');

    const otherSkillFile = path.join(skillsDir, 'other-skill', 'SKILL.md');
    fs.mkdirSync(path.dirname(otherSkillFile), { recursive: true });
    fs.writeFileSync(otherSkillFile, '# Other Skill\n', 'utf8');

    const second = await setup({ values: { '--install-dir': installDir, '--skills-dir': skillsDir } });
    assert.equal(second.changedFiles, 0);
    assert.equal(fs.readFileSync(unrelatedInstallFile, 'utf8'), 'keep me');
    assert.equal(fs.readFileSync(otherSkillFile, 'utf8'), '# Other Skill\n');
  });
});

test('refuses tampered managed file before making any changes to other planned destinations', async () => {
  await withTempDir(async (tmp) => {
    const installDir = path.join(tmp, 'install');
    const freshSkillsDir = path.join(tmp, 'fresh-skills');

    await setup({ values: { '--install-dir': installDir } });

    const readmePath = path.join(installDir, 'README.md');
    fs.appendFileSync(readmePath, '\n# local edit\n', 'utf8');

    await assert.rejects(
      () => setup({ values: { '--install-dir': installDir, '--skills-dir': freshSkillsDir } }),
      /modified managed file/i,
    );

    assert.equal(fs.existsSync(freshSkillsDir), false);
    assert.match(fs.readFileSync(readmePath, 'utf8'), /# local edit/);
  });
});

test('refuses unknown conflicting skill without creating or modifying other planned files', async () => {
  await withTempDir(async (tmp) => {
    const freshInstallDir = path.join(tmp, 'fresh-install');
    const skillsDir = path.join(tmp, 'skills');
    const conflictingSkill = path.join(skillsDir, 'agy-coordinator', 'SKILL.md');
    fs.mkdirSync(path.dirname(conflictingSkill), { recursive: true });
    fs.writeFileSync(conflictingSkill, '# Custom unmanaged skill\n', 'utf8');

    await assert.rejects(
      () => setup({ values: { '--install-dir': freshInstallDir, '--skills-dir': skillsDir } }),
      /unmanaged existing file/i,
    );

    assert.equal(fs.existsSync(freshInstallDir), false);
    assert.equal(fs.readFileSync(conflictingSkill, 'utf8'), '# Custom unmanaged skill\n');
  });
});

test('preserves customized host references and preflights before restoring missing runtime files', async () => {
  await withTempDir(async (tmp) => {
    const installDir = path.join(tmp, 'install');
    const skillsDir = path.join(tmp, 'skills');
    const flags = { values: { '--install-dir': installDir, '--skills-dir': skillsDir } };
    await setup(flags);
    const reference = path.join(skillsDir, 'agy-coordinator', 'references', 'commands.md');
    fs.appendFileSync(reference, '\nLocal customization\n');
    const missingRuntime = path.join(installDir, 'bin', 'doctor.mjs');
    fs.unlinkSync(missingRuntime);
    await assert.rejects(() => setup(flags), /modified managed file/i);
    assert.match(fs.readFileSync(reference, 'utf8'), /Local customization/);
    assert.equal(fs.existsSync(missingRuntime), false);
  });
});

test('allows identical pre-existing files and safely updates unmodified managed files', async () => {
  await withTempDir(async (tmp) => {
    const installDir = path.join(tmp, 'install');
    fs.mkdirSync(installDir, { recursive: true });
    fs.copyFileSync(path.join(REPO_ROOT, 'README.md'), path.join(installDir, 'README.md'));

    const first = await setup({ values: { '--install-dir': installDir } });
    assert.ok(first.changedFiles > 0);

    // Simulate an older unmodified managed README.md recorded in the manifest.
    const readmePath = path.join(installDir, 'README.md');
    const oldContent = Buffer.from('# Old README\n', 'utf8');
    fs.writeFileSync(readmePath, oldContent);
    const manifest = JSON.parse(fs.readFileSync(first.manifestPath, 'utf8'));
    manifest.files[readmePath] = {
      sha256: crypto.createHash('sha256').update(oldContent).digest('hex'),
    };
    fs.writeFileSync(first.manifestPath, JSON.stringify(manifest, null, 2));

    const updated = await setup({ values: { '--install-dir': installDir } });
    assert.equal(updated.changedFiles, 1);
    assert.equal(sha256(readmePath), sha256(path.join(REPO_ROOT, 'README.md')));
  });
});

test('refuses install-dir or skills-dir overlapping source checkout or runtime install', async () => {
  await withTempDir(async (tmp) => {
    await assert.rejects(
      () => setup({ values: { '--install-dir': REPO_ROOT } }),
      /overlapping source/i,
    );
    await assert.rejects(
      () => setup({ values: { '--install-dir': path.join(REPO_ROOT, 'nonexistent-sub') } }),
      /overlapping source/i,
    );
    await assert.rejects(
      () => setup({ values: { '--install-dir': path.dirname(REPO_ROOT) } }),
      /overlapping source/i,
    );

    const installDir = path.join(tmp, 'install');
    await assert.rejects(
      () => setup({ values: { '--install-dir': installDir, '--skills-dir': path.join(REPO_ROOT, 'skills') } }),
      /overlapping source/i,
    );
    await assert.rejects(
      () => setup({ values: { '--install-dir': installDir, '--skills-dir': path.join(installDir, 'skills') } }),
      /overlapping runtime install/i,
    );
    await assert.rejects(
      () => setup({ values: { '--install-dir': installDir, '--skills-dir': tmp } }),
      /overlapping runtime install/i,
    );
    assert.equal(fs.existsSync(path.join(REPO_ROOT, 'nonexistent-sub')), false);
  });
});

test('refuses symlink components and symlink destination targets', async () => {
  await withTempDir(async (tmp) => {
    const realTarget = path.join(tmp, 'real-target');
    fs.mkdirSync(realTarget, { recursive: true });
    const linkDir = path.join(tmp, 'link-dir');
    fs.symlinkSync(realTarget, linkDir, SYMLINK_DIR_TYPE);

    await assert.rejects(
      () => setup({ values: { '--install-dir': linkDir } }),
      /symlink/i,
    );
    await assert.rejects(
      () => setup({ values: { '--install-dir': path.join(linkDir, 'nested') } }),
      /symlink/i,
    );

    const cleanInstall = path.join(tmp, 'clean-install');
    await assert.rejects(
      () => setup({ values: { '--install-dir': cleanInstall, '--skills-dir': linkDir } }),
      /symlink/i,
    );

    const installWithLinkSubdir = path.join(tmp, 'install-link-sub');
    fs.mkdirSync(installWithLinkSubdir, { recursive: true });
    fs.symlinkSync(realTarget, path.join(installWithLinkSubdir, 'bin'), SYMLINK_DIR_TYPE);
    await assert.rejects(
      () => setup({ values: { '--install-dir': installWithLinkSubdir } }),
      /symlink/i,
    );

    const skillsWithLinkSubdir = path.join(tmp, 'skills-link-sub');
    fs.mkdirSync(skillsWithLinkSubdir, { recursive: true });
    fs.symlinkSync(realTarget, path.join(skillsWithLinkSubdir, 'agy-coordinator'), SYMLINK_DIR_TYPE);
    await assert.rejects(
      () => setup({ values: { '--install-dir': cleanInstall, '--skills-dir': skillsWithLinkSubdir } }),
      /symlink/i,
    );
    assert.equal(fs.existsSync(cleanInstall), false);
  });
});
