import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createController, mount} from '../web/app.mjs';
import {firstPage, loadEngine, secondPage} from './harness.mjs';

function makeDocument() {
  const doc = { activeElement: null };
  function el(tag = '') {
    const listeners = new Map();
    return {
      tag,
      children: [],
      textContent: '',
      disabled: false,
      addEventListener(event, handler) { listeners.set(event, handler); },
      appendChild(child) { this.children.push(child); },
      replaceChildren(...children) { this.children = children; },
      focus() { doc.activeElement = this; },
      dispatchTestClick() {
        if (!this.disabled) listeners.get('click')?.();
      },
    };
  }
  const ids = new Map([
    ['page-preview', el('preview')], ['page-source', el('textarea')], ['load-page', el('button')],
    ['page-status', el('output')], ['frame-revision', el('output')],
  ]);
  doc.createDocumentFragment = () => el('#fragment');
  doc.createTextNode = (text) => ({tag: '#text', textContent: text, children: []});
  doc.createElement = el;
  doc.getElementById = (id) => ids.get(id);
  return {
    doc,
    get: doc.getElementById,
    loadFromEditor(value) {
      ids.get('page-source').value = value;
      ids.get('load-page').dispatchTestClick();
    },
  };
}

const elements = (tree, tag) => [
  ...(tree.tag === tag ? [tree] : []),
  ...tree.children.flatMap(child => elements(child, tag)),
];
const textOf = (el) => (el.textContent + el.children.map(textOf).join('')).replace(/\s+/g, ' ').trim();
const visibleButtons = (host) => elements(host.get('page-preview'), 'button');
const getAction = (frame, name) => frame.actions.find(action => action.name === name);

test('both host activation paths consume the same engine-generated controls', async () => {
  const human = makeDocument();
  const humanController = mount(await loadEngine(), human.doc, firstPage);
  const agent = makeDocument();
  const agentController = mount(await loadEngine(), agent.doc, firstPage);
  const observed = agentController.observe();
  const [available, disabled] = visibleButtons(human);
  const availableAction = getAction(observed, 'Réserver');
  assert.deepEqual(visibleButtons(human).map(textOf), ['Réserver', 'Épuisé']);
  assert.equal(available.type, 'button');
  assert.equal(disabled.disabled, true);
  assert.equal(availableAction.disabled, false);
  disabled.dispatchTestClick();
  assert.equal(humanController.observe().lastAction, 0);
  available.focus();
  available.dispatchTestClick(); // Same listener native fulfillment uses; not physical input proof.
  assert.equal(agentController.invoke(observed.generation, availableAction.id), 0);
  assert.deepEqual(humanController.observe(), agentController.observe());
  for (const host of [human, agent]) {
    assert.equal(host.get('page-status').textContent, 'Activated: Réserver');
    assert.match(host.get('frame-revision').textContent, /^Frame \d+/);
  }
});

test('loading a second source re-derives rendered labels and stale agent/host events cannot change it', async () => {
  const host = makeDocument();
  const controller = mount(await loadEngine(), host.doc, firstPage);
  const old = controller.observe();
  const previousButton = visibleButtons(host)[0];
  host.loadFromEditor(secondPage);
  const current = controller.observe();
  assert.notEqual(current.generation, old.generation);
  assert.deepEqual(visibleButtons(host).map(textOf), ['Start over', 'See seats', 'Find venue']);
  assert.deepEqual(current.actions.filter(action => !action.disabled).map(action => action.name),
    visibleButtons(host).filter(button => !button.disabled).map(textOf));
  assert.ok(elements(host.get('page-preview'), 'span').some(span => textOf(span) === 'Help'));
  assert.equal(elements(host.get('page-preview'), 'a').length, 0, 'fixture links stay inert');
  assert.equal(controller.invoke(old.generation, getAction(old, 'Réserver').id), 1);
  previousButton.dispatchTestClick();
  assert.deepEqual(controller.observe(), current);
  assert.equal(host.get('page-status').textContent, 'Page loaded.');
  assert.equal(controller.invoke(current.generation, getAction(current, 'See seats').id), 0);
  assert.equal(host.get('page-status').textContent, 'Activated: See seats');
});

test('oversized editor input and wide ABI arguments are rejected without a frame replacement', async () => {
  const host = makeDocument();
  const controller = mount(await loadEngine(), host.doc, firstPage);
  const oldPreview = host.get('page-preview').children[0];
  const before = controller.observe();
  host.loadFromEditor('x'.repeat(65_537));
  assert.match(host.get('page-status').textContent, /limit/);
  assert.equal(host.get('page-preview').children[0], oldPreview);
  assert.deepEqual(controller.observe(), before);
  const action = getAction(before, 'Réserver').id;
  assert.equal(controller.invoke(before.generation + 0x1_0000_0000, action), 1);
  assert.equal(controller.invoke(before.generation, action + 0x1_0000_0000), 2);
  assert.deepEqual(controller.observe(), before);
});

test('failed loads do not publish or render a new frame', async () => {
  const renders = [];
  const controller = createController(await loadEngine(), (frame) => renders.push(frame));
  assert.equal(controller.load(firstPage), 0);
  assert.notEqual(controller.load(null), 0);
  assert.equal(renders.length, 1);
  assert.deepEqual(controller.observe(), renders[0]);
});

test('a same-label replacement cannot inherit an earlier action or unrelated focus', async () => {
  const oldSource = '<body><form><h1>Room A</h1><button>Confirm</button></form></body>';
  const newSource = '<body><form><h1>Room B</h1><button>Confirm</button></form></body>';
  const host = makeDocument();
  const controller = mount(await loadEngine(), host.doc, oldSource);
  const [oldButton] = visibleButtons(host);
  oldButton.focus();
  const old = controller.observe();

  host.loadFromEditor(newSource);
  const [newButton] = visibleButtons(host);
  const current = controller.observe();
  const newAction = getAction(current, 'Confirm');
  assert.notEqual(newButton, oldButton);
  assert.equal(textOf(newButton), textOf(oldButton));
  assert.notEqual(host.doc.activeElement, newButton, 'replacement did not inherit focus from old action');
  assert.equal(controller.invoke(old.generation, getAction(old, 'Confirm').id), 1);
  oldButton.dispatchTestClick();
  assert.equal(controller.observe().lastAction, 0);
  assert.equal(controller.invoke(current.generation, newAction.id), 0);
  assert.equal(host.get('page-status').textContent, 'Activated: Confirm');
});
