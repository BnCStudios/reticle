import {strict as assert} from 'node:assert';
import {spawnSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {fileURLToPath} from 'node:url';

const entry = fileURLToPath(new URL('./trace.mjs', import.meta.url));
const golden = readFileSync(new URL('./expected.json', import.meta.url), 'utf8');
const parsed = JSON.parse(golden);
const run = (args, input = '') => {
  const result = spawnSync(process.execPath, [entry, ...args], {input, encoding: 'utf8', timeout: 5000});
  assert.equal(result.error, undefined);
  assert.equal(result.signal, null);
  return result;
};
const reject = (input) => {
  const result = run(['verify'], input);
  assert.equal(result.status, 1);
  assert.equal(result.stdout, '');
  assert.equal(result.stderr, 'Interaction trace verification failed.\n');
};
const altered = (modify) => {
  const copy = structuredClone(parsed);
  modify(copy);
  return JSON.stringify(copy) + '\n';
};

test('record runs the real fixture against the locked canonical transcript', () => {
  const record = run(['record']);
  assert.equal(record.status, 0, record.stderr);
  assert.equal(record.stderr, '');
  assert.equal(record.stdout, golden);
});

test('record is byte-stable across clean host processes', () => {
  const first = run(['record']);
  const second = run(['record']);
  assert.equal(first.status, 0);
  assert.equal(second.status, 0);
  assert.equal(first.stdout, second.stdout);
});

test('verify re-runs the real fixture and acknowledges its full length', () => {
  const result = run(['verify'], golden);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, 'verified 11 transitions\n');
});

test('verify rejects changed sequence and swapped actor operations', () => {
  reject(altered(t => { t.steps[4].seq = 4; }));
  reject(altered(t => { [t.steps[7].actor, t.steps[8].actor] = [t.steps[8].actor, t.steps[7].actor]; }));
});

test('verify rejects changed revision, action outcome, or selection', () => {
  reject(altered(t => { t.steps[5].after += 1; }));
  reject(altered(t => { t.steps[6].outcome = 'accepted'; }));
  reject(altered(t => { t.steps[9].hasSelection = false; }));
});

test('verify demands the complete trace, not a valid prefix', () => {
  reject(altered(t => { t.steps.pop(); }));
  reject(golden.slice(0, -2));
  reject(golden + golden);
});

test('record emits allowlisted fields only; verify never echoes injected text', () => {
  const result = run(['record']);
  assert.equal(result.status, 0);
  const trace = JSON.parse(result.stdout);
  assert.deepEqual(Object.keys(trace), ['schema', 'fixture', 'steps']);
  for (const step of trace.steps) {
    assert.deepEqual(Object.keys(step), ['seq', 'actor', 'operation', 'before', 'after', 'outcome', 'hasSelection']);
  }
  assert.doesNotMatch(result.stdout, /Fixture-only|Confirm|Wait|Cancel|Page rejected|Activated:|<main>/);
  reject(altered(t => { t.steps[8].page = 'synthetic-redaction-sentinel'; }));
});

test('verify rejects oversized input and non-canonical shape without output', () => {
  reject('q'.repeat(16385));
  reject(golden.replace('"fixture":', '"fixture":"extra","fixture":'));
  reject(' ' + golden);
});

test('unknown commands fail before fixture access', () => {
  const result = run(['describe']);
  assert.equal(result.status, 2);
  assert.equal(result.stdout, '');
  assert.equal(result.stderr, 'Usage: node trace.mjs record|verify\n');
});
