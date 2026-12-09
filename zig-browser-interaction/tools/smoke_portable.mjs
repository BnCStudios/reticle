import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const portable = readFileSync(process.argv[2], "utf8");
const script = portable.match(/<script id="interaction-module" type="module">([\s\S]*?)<\/script>/);
const wasm = portable.match(/<script id="interaction-wasm" type="application\/octet-stream">([A-Za-z0-9+/=]+)<\/script>/);
assert.ok(script && wasm, "inline JS and WASM must both be present");
assert.ok(portable.includes(`'sha256-${createHash("sha256").update(script[1]).digest("base64")}'`));
assert.ok(portable.includes("connect-src 'none'"));

function element() {
  const listeners = new Map();
  return {
    textContent: "",
    listen: listeners,
    addEventListener(event, handler) { listeners.set(event, handler); },
    replaceChildren(...children) { this.children = children; },
    focus() {},
  };
}

const elements = new Map(["action-slot", "replace-control", "shift-status", "frame-revision"]
  .map(id => [id, element()]));
const doc = {
  getElementById: id => elements.get(id),
  createElement: () => element(),
  querySelector(id) {
    assert.equal(id, "#interaction-wasm");
    return { textContent: wasm[1] };
  },
};

globalThis.fetch = () => assert.fail("the portable demo attempted a fetch");
const src = `data:text/javascript;base64,${Buffer.from(script[1]).toString("base64")}`;
const { start } = await import(src);
const host = {};
await start(doc, host);

assert.equal(elements.get("shift-status").textContent, "This shift is available.");
const stale = host.volunteerDemo.observe();
elements.get("replace-control").listen.get("click")();
const fresh = host.volunteerDemo.observe();
assert.notEqual(fresh.target, stale.target);
assert.equal(host.volunteerDemo.invoke(stale.generation, stale.target), 1);
assert.equal(elements.get("shift-status").textContent, "This shift is available.");
assert.equal(host.volunteerDemo.invoke(fresh.generation, fresh.target), 0);
assert.equal(elements.get("shift-status").textContent, "Shift confirmed.");
console.log("Self-contained module booted; stale action rejected; fresh action confirmed; zero fetch calls (Node DOM stub).");
