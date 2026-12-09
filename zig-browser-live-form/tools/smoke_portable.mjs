import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const portable = readFileSync(process.argv[2], "utf8");
const script = portable.match(/<script id="interaction-module" type="module">([\s\S]*?)<\/script>/);
const wasm = portable.match(/<script id="interaction-wasm" type="application\/octet-stream">([A-Za-z0-9+/=]+)<\/script>/);
assert.ok(script && wasm, "inline JS and WASM must both be present");
assert.ok(portable.includes(`'sha256-${createHash("sha256").update(script[1]).digest("base64")}'`));
assert.ok(portable.includes("connect-src 'none'"));

const renderText = (element) => element.textContent + element.children.map(renderText).join("");
function element(tag, textContent = "") {
  const listeners = new Map();
  return {
    tag,
    textContent,
    children: [],
    disabled: false,
    addEventListener(event, handler) { listeners.set(event, handler); },
    appendChild(child) { this.children.push(child); },
    replaceChildren(...children) { this.children = children; },
    click() { if (!this.disabled) listeners.get("click")?.(); },
    focus() {},
  };
}

const elements = new Map(["page-preview", "page-source", "load-page", "frame-revision", "page-status"]
  .map(id => [id, element(id)]));
const doc = {
  getElementById: id => elements.get(id),
  createElement: element,
  createDocumentFragment: () => element("fragment"),
  createTextNode: value => element("#text", value),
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
const agent = host.liveFormDemo;
const status = elements.get("page-status");
const preview = elements.get("page-preview");
const input = elements.get("page-source");
const load = elements.get("load-page");
assert.match(renderText(preview), /Neighborhood reading room/);
assert.equal(status.textContent, "Page loaded.");
const old = agent.observe();
const first = old.actions.find(action => !action.disabled);
assert.ok(first);

input.value = "<body><main><h1>Reading room pilot</h1><button>Confirm shift</button></main></body>";
load.click();
const fresh = agent.observe();
assert.notEqual(fresh.generation, old.generation);
assert.equal(agent.invoke(old.generation, first.id), 1);
assert.equal(status.textContent, "Page loaded.");
assert.match(renderText(preview), /Reading room pilot/);
assert.equal(fresh.actions.length, 1);
assert.equal(fresh.actions[0].name, "Confirm shift");
assert.equal(agent.invoke(fresh.generation, fresh.actions[0].id), 0);
assert.equal(status.textContent, "Activated: Confirm shift");
console.log("Portable page loaded Zig, parsed edited HTML, rejected stale action, and confirmed fresh action without fetch calls (Node DOM stub).");
