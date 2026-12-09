import assert from 'node:assert/strict';
import {test} from 'node:test';
import {buttons, firstPage, labeled, loadBytes, loadEngine, loadPage, secondPage, snapshot} from './harness.mjs';

test('page descriptions produce different ordered buttons and intact UTF-8', async () => {
  const engine = await loadEngine();
  assert.equal(loadPage(engine, firstPage), 0);
  const first = snapshot(engine);
  assert.deepEqual(buttons(first).map(node => node.text), ['Réserver', 'Épuisé']);
  assert.ok(labeled(first, 3).some(node => node.text === 'Marché'));
  assert.equal(buttons(first)[0].disabled, false);
  assert.equal(buttons(first)[1].disabled, true);
  assert.ok(buttons(first)[0].action > 0);
  for (const [index, node] of first.nodes.entries()) {
    if (node.parent !== null) assert.ok(node.parent < index, 'tree parent must precede its child');
  }
  assert.equal(loadPage(engine, secondPage), 0);
  const second = snapshot(engine);
  assert.notEqual(second.generation, first.generation);
  assert.deepEqual(buttons(second).map(node => node.text), ['Start over', 'See seats', 'Find venue']);
  assert.ok(labeled(second, 3).some(node => node.text === '会場'));
  assert.ok(labeled(second, 7).some(node => node.text === 'Help'));
  const ids = buttons(second).map(node => node.action);
  assert.ok(ids.every(id => id > 0));
  assert.equal(new Set(ids).size, ids.length, 'page controls cannot alias one another');
});

test('invalid and oversized input do not displace the still actionable current page', async () => {
  const engine = await loadEngine();
  assert.equal(loadPage(engine, firstPage), 0);
  const good = snapshot(engine);
  const safe = buttons(good)[0];
  assert.notEqual(loadBytes(engine, Uint8Array.of(0xff)), 0, 'invalid UTF-8 must fail');
  assert.deepEqual(snapshot(engine), good, 'failed parse must not mutate current content or revision');
  assert.notEqual(engine.load_page(65_537), 0, 'oversized input must fail before buffer read');
  assert.deepEqual(snapshot(engine), good, 'failed bounds check must not mutate current content or revision');
  assert.equal(engine.activate(good.generation, safe.action), 0);
  assert.equal(engine.last_action() >>> 0, safe.action);
});

test('disabled controls are unavailable; a fresh handle activates once after replacement', async () => {
  const engine = await loadEngine();
  assert.equal(loadPage(engine, firstPage), 0);
  const old = snapshot(engine);
  const [oldAction, disabled] = buttons(old);
  if (disabled.action !== 0) assert.equal(engine.activate(old.generation, disabled.action), 3);
  else assert.notEqual(engine.activate(old.generation, disabled.action), 0);
  assert.deepEqual(snapshot(engine), old, 'disabled actions cannot change state');
  assert.equal(loadPage(engine, secondPage), 0);
  const current = snapshot(engine);
  const newAction = buttons(current)[1].action;
  assert.equal(engine.activate(old.generation, oldAction.action), 1);
  assert.deepEqual(snapshot(engine), current, 'stale observation cannot actuate any replacement');
  const unknown = 0xffff_fffe;
  assert.ok(current.nodes.every(node => node.action !== unknown));
  assert.equal(engine.activate(current.generation, unknown), 2);
  assert.deepEqual(snapshot(engine), current, 'invalid handle cannot change state');
  assert.equal(engine.activate(current.generation, newAction), 0);
  const applied = snapshot(engine);
  assert.equal(applied.lastAction, newAction);
  assert.notEqual(engine.activate(current.generation, newAction), 0);
  assert.notEqual(engine.activate(applied.generation, newAction), 0);
  assert.deepEqual(snapshot(engine), applied, 'duplicate dispatch cannot cause another transition');
});
