import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

export const firstPage = '<body><form><h1>Marché</h1><p>Choose an option.</p><button>Réserver</button><button disabled>Épuisé</button></form></body>';
export const secondPage = '<body><form><h1>会場</h1><p>Doors open at six.</p><button>Start over</button><button>See seats</button><button>Find venue</button><a href="#help">Help</a></form></body>';

const required = [
  'input_buffer', 'load_page', 'generation', 'node_count', 'node_kind',
  'node_parent', 'node_text_ptr', 'node_text_len', 'node_action',
  'node_disabled', 'last_action', 'activate',
];

export async function loadEngine() {
  const path = process.env.LIVE_FORM_WASM || new URL('../zig-out/demo/live-form.wasm', import.meta.url);
  const {instance} = await WebAssembly.instantiate(await readFile(path));
  for (const name of required) {
    assert.equal(typeof instance.exports[name], 'function', `missing WASM ABI export: ${name}`);
  }
  assert.ok(instance.exports.memory instanceof WebAssembly.Memory, 'wasm exports linear memory');
  return instance.exports;
}

export function loadBytes(engine, data) {
  const offset = engine.input_buffer() >>> 0;
  new Uint8Array(engine.memory.buffer, offset, data.length).set(data);
  return engine.load_page(data.length);
}

export const loadPage = (engine, page) => loadBytes(engine, new TextEncoder().encode(page));

export function snapshot(engine) {
  const decoder = new TextDecoder('utf-8', {fatal: true});
  const nodes = [];
  for (let index = 0; index < (engine.node_count() >>> 0); index += 1) {
    const length = engine.node_text_len(index) >>> 0;
    const pointer = engine.node_text_ptr(index) >>> 0;
    const parent = engine.node_parent(index) >>> 0;
    nodes.push({
      kind: engine.node_kind(index) >>> 0,
      parent: parent === 0xffff_ffff ? null : parent,
      text: length ? decoder.decode(new Uint8Array(engine.memory.buffer, pointer, length)) : '',
      action: engine.node_action(index) >>> 0,
      disabled: engine.node_disabled(index) !== 0,
    });
  }
  return {generation: engine.generation() >>> 0, lastAction: engine.last_action() >>> 0, nodes};
}

export function labeled(frame, kind) {
  const labels = frame.nodes.map(() => '');
  for (let i = labels.length - 1; i >= 0; i -= 1) {
    const node = frame.nodes[i];
    labels[i] = node.text + labels[i];
    if (node.parent !== null) labels[node.parent] = labels[i] + labels[node.parent];
  }
  return frame.nodes.flatMap((node, i) => node.kind === kind
    ? [{...node, text: labels[i].replace(/\s+/g, ' ').trim()}] : []);
}

export const buttons = (frame) => labeled(frame, 5);
