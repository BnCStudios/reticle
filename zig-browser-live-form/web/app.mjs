const U32_MAX = 0xffff_ffff;
const SOURCE_LIMIT = 64 * 1024;
const NODE_LIMIT = 4096;
const HOST_INPUT_LIMIT = 254;
const TAGS = Object.freeze({ 1: "div", 3: "h2", 4: "p", 5: "button", 6: "section", 7: "span" });
const TEXT = new TextDecoder("utf-8", { fatal: true });
const ENCODE = new TextEncoder();

export const STARTER = `<body>
  <main>
    <h1>Neighborhood reading room</h1>
    <p>Choose a volunteer role for Saturday morning.</p>
    <section>
      <h2>Available roles</h2>
      <button>Sign up for book sorting</button>
      <button>Sign up for front desk</button>
      <button disabled>Sign up for inventory</button>
    </section>
    <p><a href="/about">About the reading room</a></p>
  </main>
</body>`;

function isU32(value) {
  return Number.isInteger(value) && value >= 0 && value <= U32_MAX;
}

function readText(wasm, index) {
  const bytes = wasm.memory.buffer;
  const offset = wasm.node_text_ptr(index) >>> 0;
  const length = wasm.node_text_len(index) >>> 0;
  if (length === 0) return "";
  if (offset > bytes.byteLength || length > bytes.byteLength - offset) {
    throw new RangeError("Invalid page text span.");
  }
  return TEXT.decode(new Uint8Array(bytes, offset, length));
}

/** Display and agent API both consume the same resolved Zig frame. */
export function createController(wasm, render = () => {}) {
  function observe() {
    const generation = wasm.generation() >>> 0;
    const lastAction = wasm.last_action() >>> 0;
    const count = wasm.node_count() >>> 0;
    if (count > NODE_LIMIT) throw new RangeError("Invalid node count.");
    const nodes = [];
    for (let index = 0; index < count; index++) {
      const parent = wasm.node_parent(index) >>> 0;
      const kind = wasm.node_kind(index) >>> 0;
      const action = wasm.node_action(index) >>> 0;
      const disabled = wasm.node_disabled(index) !== 0;
      nodes.push(Object.freeze({
        kind, parent: parent === U32_MAX ? null : parent, text: readText(wasm, index), action, disabled,
      }));
    }
    const actions = [];
    for (const node of nodes) {
      if (node.kind === 5 && node.action !== 0) {
        actions.push(Object.freeze({
          id: node.action, role: "button", name: node.text.replace(/\s+/g, " ").trim(), disabled: node.disabled,
        }));
      }
    }
    return Object.freeze({
      generation, lastAction, nodes: Object.freeze(nodes), actions: Object.freeze(actions),
    });
  }

  function load(html) {
    if (typeof html !== "string" || html.length > SOURCE_LIMIT) return HOST_INPUT_LIMIT;
    const encoded = ENCODE.encode(html);
    const pointer = wasm.input_buffer() >>> 0;
    const buffer = wasm.memory.buffer;
    const engineLimit = typeof wasm.input_capacity === "function" ? wasm.input_capacity() >>> 0 : SOURCE_LIMIT;
    if (encoded.length > Math.min(SOURCE_LIMIT, engineLimit) || pointer > buffer.byteLength ||
        encoded.length > buffer.byteLength - pointer) return HOST_INPUT_LIMIT;
    new Uint8Array(buffer, pointer, encoded.length).set(encoded);
    const code = wasm.load_page(encoded.length) >>> 0;
    if (code === 0) render(observe(), "load");
    return code;
  }

  function invoke(generation, action) {
    if (!isU32(generation)) return 1;
    if (!isU32(action) || action === 0) return 2;
    const code = wasm.activate(generation, action) >>> 0;
    if (code === 0) render(observe(), "activate");
    return code;
  }

  return Object.freeze({ observe, load, invoke });
}

function presentNodes(doc, frame, activate) {
  const buttons = new Map();
  const fragment = doc.createDocumentFragment();
  const elements = [];
  for (const [index, node] of frame.nodes.entries()) {
    const element = node.kind === 2
      ? doc.createTextNode(node.text)
      : doc.createElement(TAGS[node.kind] ?? "span");
    if (node.kind !== 2) {
      if (node.text) element.appendChild(doc.createTextNode(node.text));
      if (node.kind === 7) {
        element.className = "inert-link";
        element.title = "Navigation is disabled in this local demo.";
      }
      if (node.kind === 5) {
        element.type = "button";
        element.disabled = node.disabled || node.action === 0;
        if (node.action !== 0) buttons.set(node.action, element);
        const action = node.action;
        element.addEventListener("click", () => activate(frame.generation, action));
      }
    }
    if (node.parent === null) fragment.appendChild(element);
    else if (frame.nodes[node.parent]?.kind !== 2 && node.parent < index) elements[node.parent].appendChild(element);
    else throw new RangeError("Invalid text parent.");
    elements.push(element);
  }
  return { fragment, buttons };
}

export function mount(wasm, doc, initialSource = STARTER) {
  const preview = doc.getElementById("page-preview");
  const source = doc.getElementById("page-source");
  const load = doc.getElementById("load-page");
  const revision = doc.getElementById("frame-revision");
  const status = doc.getElementById("page-status");
  if (!preview || !source || !load || !revision || !status) {
    throw new Error("The page host is missing a required control.");
  }
  let priorButtons = new Map();
  let selectedLabel = "";
  let oldFrame = null;
  const controller = createController(wasm, render);

  function render(frame, reason) {
    const focusedId = [...priorButtons].find(([, element]) => element === doc.activeElement)?.[0];
    const prepared = presentNodes(doc, frame, invoke);
    const pressed = oldFrame?.actions.find(action => action.id === frame.lastAction);
    if (pressed && frame.lastAction !== 0) selectedLabel = pressed.name;
    if (frame.lastAction === 0) selectedLabel = "";
    preview.replaceChildren(prepared.fragment);
    priorButtons = prepared.buttons;
    oldFrame = frame;
    const enabled = frame.actions.filter(action => !action.disabled).length;
    revision.textContent = `Frame ${frame.generation} · ${enabled} enabled`;
    status.textContent = selectedLabel ? `Activated: ${selectedLabel}` : "Page loaded.";
    if (focusedId !== undefined) {
      const same = priorButtons.get(focusedId);
      if (reason !== "load" && same && !same.disabled) same.focus();
      else status.focus();
    }
  }

  function invoke(generation, action) {
    return controller.invoke(generation, action);
  }

  function loadPage() {
    const result = controller.load(source.value);
    if (result !== 0) {
      status.textContent = result === HOST_INPUT_LIMIT ? "This input exceeds the demo’s source limit."
        : `Page rejected (code ${result}).`;
    }
  }

  source.value = initialSource;
  load.addEventListener("click", loadPage);
  load.disabled = false;
  loadPage();
  return controller;
}

export async function start(doc = document, win = window) {
  const embedded = doc.querySelector("#interaction-wasm");
  let bytes;
  if (embedded) {
    bytes = Uint8Array.from(atob(embedded.textContent.trim()), ch => ch.charCodeAt(0));
  } else {
    const response = await fetch(new URL("./live-form.wasm", import.meta.url));
    if (!response.ok) throw new Error("The Zig page engine did not load.");
    bytes = await response.arrayBuffer();
  }
  const { instance } = await WebAssembly.instantiate(bytes);
  const controller = mount(instance.exports, doc);
  win.liveFormDemo = Object.freeze({ observe: controller.observe, invoke: controller.invoke });
  return controller;
}

if (typeof document !== "undefined" && typeof window !== "undefined") {
  void start().catch(error => {
    const status = document.getElementById("page-status");
    if (status) status.textContent = "Couldn’t start the page engine.";
    console.error(error);
  });
}
