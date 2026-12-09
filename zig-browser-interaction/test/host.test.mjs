import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createController, mount} from '../web/app.mjs';
import {loadEngine} from './harness.mjs';

function makeDocument() {
  const doc = {activeElement: null};
  function el() {
    const listeners = new Map();
    return {
      children: [],
      textContent: '',
      disabled: false,
      addEventListener(event, handler) { listeners.set(event, handler); },
      replaceChildren(...children) { this.children = children; },
      focus() { doc.activeElement = this; },
      dispatchTestClick() {
        if (!this.disabled) listeners.get('click')?.();
      },
    };
  }

  const ids = new Map([
    ['action-slot', el()], ['replace-control', el()],
    ['shift-status', el()], ['frame-revision', el()],
  ]);
  doc.createElement = el;
  doc.getElementById = (id) => ids.get(id);
  return {doc, get: doc.getElementById};
}

test('the host and agent API resolve to the same committed page state', async () => {
  const human = makeDocument();
  const humanController = mount(await loadEngine(), human.doc);
  const agent = makeDocument();
  const agentController = mount(await loadEngine(), agent.doc);
  const observed = agentController.observe();
  const button = human.get('action-slot').children[0];

  assert.equal(observed.actions.length, 1);
  assert.equal(button.type, 'button', 'host must use native keyboard-capable control');
  assert.equal(button.textContent, observed.actions[0].name);
  assert.equal(human.get('frame-revision').textContent, `Frame ${observed.generation}`);
  assert.equal(human.get('shift-status').textContent, 'This shift is available.');

  // This exercises the shared click handler, not physical browser pointer or keyboard input.
  button.focus();
  button.dispatchTestClick();
  assert.equal(agentController.invoke(observed.generation, observed.actions[0].id), 0);
  assert.deepEqual(humanController.observe(), agentController.observe());
  for (const host of [human, agent]) {
    assert.equal(host.get('shift-status').textContent, 'Shift confirmed.');
    assert.equal(host.get('action-slot').children.length, 0);
    assert.equal(host.get('replace-control').disabled, true);
  }
  assert.equal(human.doc.activeElement, human.get('shift-status'), 'focus is not left on removed button');
});

test('same-label replacement rejects a stale agent action and old host callback', async () => {
  const host = makeDocument();
  const controller = mount(await loadEngine(), host.doc);
  const before = controller.observe();
  const oldButton = host.get('action-slot').children[0];
  oldButton.focus();
  host.get('replace-control').dispatchTestClick();

  const after = controller.observe();
  const newButton = host.get('action-slot').children[0];
  assert.notEqual(oldButton, newButton, 'the same label is on a new element');
  assert.equal(oldButton.textContent, newButton.textContent);
  assert.equal(host.doc.activeElement, newButton);
  assert.equal(host.get('frame-revision').textContent, `Frame ${after.generation}`);

  assert.equal(controller.invoke(before.generation, before.actions[0].id), 1);
  oldButton.dispatchTestClick();
  assert.equal(host.get('shift-status').textContent, 'This shift is available.');
  assert.deepEqual(controller.observe(), after);
  assert.equal(controller.invoke(after.generation, after.actions[0].id), 0);
  assert.equal(host.get('shift-status').textContent, 'Shift confirmed.');
});

test('wide JS values cannot wrap to a valid WASM action ID or generation', async () => {
  const engine = await loadEngine();
  const renderEvents = [];
  const controller = createController(engine, (frame) => renderEvents.push(frame));
  const current = controller.observe();

  assert.equal(controller.invoke(current.generation + 0x1_0000_0000, current.target), 1);
  assert.equal(controller.invoke(current.generation, current.target + 0x1_0000_0000), 2);
  assert.deepEqual(controller.observe(), current);
  assert.deepEqual(renderEvents, [], 'rejected actions should not trigger renders');
  assert.equal(controller.invoke(current.generation, current.target), 0);
  assert.deepEqual(renderEvents, [controller.observe()]);
});
