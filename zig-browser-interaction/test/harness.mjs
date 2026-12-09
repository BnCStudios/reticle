import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

export async function loadEngine() {
  const file = process.env.INTERACTION_WASM || new URL('../dist/interaction.wasm', import.meta.url);
  const {instance} = await WebAssembly.instantiate(await readFile(file));
  for (const name of ['generation', 'target', 'phase', 'replace_target', 'activate']) {
    assert.equal(typeof instance.exports[name], 'function', `missing WASM ABI export: ${name}`);
  }
  return instance.exports;
}

