import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);
const changelog = join(mkdtempSync(join(tmpdir(), 'notes-')), 'CHANGELOG.md');
writeFileSync(
  changelog,
  `# Changelog

## [Unreleased]

## [1.10.0] - 2026-12-20

### Added

- Ten.

## [1.1.0] - 2026-12-18

### Fixed

- One.

## [1.0.0] - 2026-12-17

- First.

[Unreleased]: https://example.com/compare/v1.10.0...HEAD
[1.0.0]: https://example.com/releases/tag/v1.0.0
`,
);
const notes = (version) => run('scripts/release-notes.sh', [version, changelog]);

test('the section of the version, nothing else', async () => {
  assert.equal((await notes('1.1.0')).stdout, '### Fixed\n\n- One.\n');
});

test('the last section stops at the link references', async () => {
  assert.equal((await notes('1.0.0')).stdout, '- First.\n');
});

test('1.1.0 is not 1.10.0', async () => {
  assert.equal((await notes('1.10.0')).stdout, '### Added\n\n- Ten.\n');
});

test('fails for a version without a section', async () => {
  await assert.rejects(notes('2.0.0'), /no section \[2\.0\.0\]/);
});
