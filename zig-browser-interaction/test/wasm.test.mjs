import assert from 'node:assert/strict';
import {test} from 'node:test';

import {loadEngine} from './harness.mjs';

const read = (engine) => ({
  generation: engine.generation() >>> 0,
  target: engine.target() >>> 0,
  phase: engine.phase(),
});

test('current named action confirms a volunteer shift exactly once', async () => {
  const engine = await loadEngine();
  const ready = read(engine);
  assert.ok(ready.target > 0);
  assert.equal(ready.phase, 0);
  assert.equal(engine.activate(ready.generation, ready.target), 0);
  const confirmed = read(engine);
  assert.equal(confirmed.phase, 1);
  assert.notEqual(engine.activate(ready.generation, ready.target), 0, 'replay must not reactivate');
  assert.notEqual(engine.activate(confirmed.generation, confirmed.target), 0, 'nothing remains to confirm');
  assert.deepEqual(read(engine), confirmed, 'denied actions do not mutate current state');
});

test('replacement invalidates the old observation; current observation can recover', async () => {
  const engine = await loadEngine();
  const old = read(engine);
  engine.replace_target();
  const current = read(engine);
  assert.notEqual(current.generation, old.generation);
  assert.notEqual(current.target, old.target);
  assert.ok(current.target > 0);
  assert.equal(current.phase, 0);
  assert.equal(engine.activate(old.generation, old.target), 1);
  assert.equal(engine.activate(current.generation, old.target), 2);
  assert.deepEqual(read(engine), current, 'rejected activation must not change the frame');
  assert.equal(engine.activate(current.generation, current.target), 0);
  assert.equal(read(engine).phase, 1);
});

test('an unknown target for the current generation is rejected without mutation', async () => {
  const engine = await loadEngine();
  const current = read(engine);
  const unknown = current.target === 0x7fffffff ? 0x7ffffffe : 0x7fffffff;
  assert.equal(engine.activate(current.generation, unknown), 2);
  assert.deepEqual(read(engine), current);
  assert.equal(engine.activate(current.generation, current.target), 0);
});
