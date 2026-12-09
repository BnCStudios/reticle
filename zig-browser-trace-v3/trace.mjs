#!/usr/bin/env node
import {strict as assert} from 'node:assert';
import {readFile} from 'node:fs/promises';
import {stdin, stdout, stderr} from 'node:process';
import {mount} from '../zig-browser-live-form/web/app.mjs';

const INITIAL = '<main><h1>Fixture-only: room A</h1><button>Confirm</button><button disabled>Wait</button></main>';
const REPLACEMENT = '<main><h1>Fixture-only: room B</h1><button>Confirm</button><button>Cancel</button></main>';
const SCHEMA = 'zig-local-interaction-trace/1';
const MAX_TRACE_BYTES = 16384;

function makeDocument() {
  const doc = {activeElement: null};
  const element = (kind) => {
    const listeners = new Map();
    return {
      kind, children: [], textContent: '', disabled: false,
      addEventListener(name, handler) { listeners.set(name, handler); },
      appendChild(child) { this.children.push(child); },
      replaceChildren(...children) { this.children = children; },
      focus() { doc.activeElement = this; },
      click() {
        if (this.disabled) return false;
        const handler = listeners.get('click');
        if (!handler) return false;
        handler();
        return true;
      },
    };
  };
  const elements = new Map([
    ['page-preview', element('preview')], ['page-source', element('textarea')],
    ['load-page', element('button')], ['page-status', element('output')],
    ['frame-revision', element('output')],
  ]);
  doc.getElementById = (id) => elements.get(id);
  doc.createElement = element;
  doc.createDocumentFragment = () => element('fragment');
  doc.createTextNode = (textContent) => ({kind: 'text', textContent, children: []});
  const visit = (node, out) => {
    if (node.kind === 'button') out.push(node);
    for (const child of node.children) visit(child, out);
    return out;
  };
  return {
    doc,
    buttons: () => visit(elements.get('page-preview'), []),
    load(html) {
      elements.get('page-source').value = html;
      assert.equal(elements.get('load-page').click(), true);
    },
    statusElement: () => elements.get('page-status'),
    status: () => elements.get('page-status').textContent,
  };
}

async function runFixture(wasmBytes) {
  const newHost = async () => {
    const {instance} = await WebAssembly.instantiate(wasmBytes);
    const host = makeDocument();
    return {...host, ctl: mount(instance.exports, host.doc, INITIAL)};
  };
  const human = await newHost();
  const agent = await newHost();
  const steps = [];

  // Labels, HTML, URLs, identifiers, digests of page data and host strings are
  // deliberately absent from the wire object. Constants describe the fixture's
  // transitions, not values obtained from the DOM.
  function record(host, actor, operation, before, outcome) {
    const now = host.ctl.observe();
    steps.push({
      seq: steps.length + 1, actor, operation, before, after: now.generation,
      outcome, hasSelection: now.lastAction !== 0,
    });
  }
  function expectUnchanged(host, before) {
    assert.deepEqual(host.ctl.observe(), before);
  }

  const first = human.ctl.observe();
  assert.deepEqual(first, agent.ctl.observe());
  assert.equal(first.generation, 1);
  assert.equal(first.lastAction, 0);
  const [confirm, disabled] = human.buttons();
  assert.equal(disabled.disabled, true);
  assert.equal(first.actions.filter(x => !x.disabled).length, 1);
  const oldAction = first.actions.find(x => !x.disabled);
  record(human, 'fixture', 'mount-both', 0, 'accepted');

  assert.equal(disabled.click(), false);
  expectUnchanged(human, first);
  record(human, 'human-model', 'disabled-click', first.generation, 'suppressed');

  human.load('<button>');
  expectUnchanged(human, first);
  assert.match(human.status(), /^Page rejected/);
  record(human, 'human-model', 'invalid-editor-load', first.generation, 'rejected');

  for (const host of [human, agent]) host.load(REPLACEMENT);
  const second = human.ctl.observe();
  assert.deepEqual(second, agent.ctl.observe());
  assert.equal(second.generation, first.generation + 1);
  assert.equal(second.lastAction, 0);
  assert.equal(second.actions.length, 2);
  assert.equal(second.actions[0].name, oldAction.name);  // Same label is not the same observation.
  assert.notEqual(human.buttons()[0], confirm);
  record(human, 'fixture', 'replace-both', first.generation, 'accepted');

  assert.equal(confirm.click(), true);  // Saved event listener fires with its original generation.
  expectUnchanged(human, second);
  record(human, 'human-model', 'detached-click', second.generation, 'rejected');

  assert.equal(agent.ctl.invoke(first.generation, oldAction.id), 1);
  expectUnchanged(agent, second);
  record(agent, 'agent', 'stale-invoke', second.generation, 'rejected');

  const neverIssued = 0xffff_fffe;
  assert.ok(!second.actions.some(action => action.id === neverIssued));
  assert.equal(agent.ctl.invoke(second.generation, neverIssued), 2);
  expectUnchanged(agent, second);
  record(agent, 'agent', 'unknown-invoke', second.generation, 'rejected');

  const target = second.actions[1].id;
  const chosen = human.buttons()[1];
  chosen.focus();
  assert.equal(chosen.click(), true);
  const selected = human.ctl.observe();
  assert.equal(selected.generation, second.generation + 1);
  assert.equal(selected.lastAction, target);
  assert.equal(human.doc.activeElement, human.statusElement());
  record(human, 'human-model', 'fresh-click', second.generation, 'accepted');

  assert.equal(agent.ctl.invoke(second.generation, target), 0);
  assert.deepEqual(agent.ctl.observe(), selected);
  assert.equal(agent.status(), human.status());
  record(agent, 'agent', 'fresh-invoke', second.generation, 'accepted');

  // Try at current revision too; stale-revision rejection must not mask the duplicate check.
  assert.notEqual(agent.ctl.invoke(selected.generation, target), 0);
  expectUnchanged(agent, selected);
  record(agent, 'agent', 'duplicate-invoke', selected.generation, 'rejected');

  for (const host of [human, agent]) host.load(INITIAL);
  const reset = human.ctl.observe();
  assert.deepEqual(reset, agent.ctl.observe());
  assert.equal(reset.generation, selected.generation + 1);
  assert.equal(reset.lastAction, 0);
  record(human, 'fixture', 'reset-both', selected.generation, 'accepted');

  return {schema: SCHEMA, fixture: 'two-room-confirm-v1', steps};
}

async function readBounded() {
  const chunks = [];
  let length = 0;
  for await (const bytes of stdin) {
    length += bytes.length;
    if (length > MAX_TRACE_BYTES) throw new Error('oversized');
    chunks.push(bytes);
  }
  return Buffer.concat(chunks, length);
}

async function main() {
  const [command, ...extra] = process.argv.slice(2);
  if (!['record', 'verify'].includes(command) || extra.length) return 2;
  const supplied = command === 'verify' ? await readBounded() : null;
  const wasm = await readFile(new URL('./out/demo/live-form.wasm', import.meta.url));
  const trace = await runFixture(wasm);
  const expected = Buffer.from(JSON.stringify(trace) + '\n');
  if (command === 'record') stdout.write(expected);
  else if (!supplied.equals(expected)) return 1;
  else stdout.write(`verified ${trace.steps.length} transitions\n`);
  return 0;
}

try {
  process.exitCode = await main();
} catch {
  process.exitCode = 1;
}
if (process.exitCode === 1) stderr.write('Interaction trace verification failed.\n');
if (process.exitCode === 2) stderr.write('Usage: node trace.mjs record|verify\n');
