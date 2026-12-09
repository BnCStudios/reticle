const MAX_U32 = 0xffff_ffff;
const NO_ACTIONS = Object.freeze([]);
const READY = 0;
const LABEL = "Confirm shift";

function isU32(value) {
  return Number.isInteger(value) && value >= 0 && value <= MAX_U32;
}

/** All UI and agent commands are checked by the same WASM state machine. */
export function createController(wasmExports, render = () => {}) {
  function observe() {
    const generation = wasmExports.generation() >>> 0;
    const target = wasmExports.target() >>> 0;
    const phase = wasmExports.phase() >>> 0;
    const actions = phase === READY && target !== 0
      ? Object.freeze([Object.freeze({ id: target, role: "button", name: LABEL })])
      : NO_ACTIONS;
    return Object.freeze({ generation, target, phase, actions });
  }

  function invoke(observedGeneration, target) {
    if (!isU32(observedGeneration)) return 1;
    if (!isU32(target) || target === 0) return 2;
    const result = wasmExports.activate(observedGeneration, target) >>> 0;
    if (result === 0) render(observe());
    return result;
  }

  function replaceTarget() {
    const result = wasmExports.replace_target() >>> 0;
    if (result === 0) render(observe());
    return result;
  }

  return Object.freeze({ observe, invoke, replaceTarget });
}

export function mount(wasmExports, doc) {
  const actionSlot = doc.getElementById("action-slot");
  const replace = doc.getElementById("replace-control");
  const status = doc.getElementById("shift-status");
  const revision = doc.getElementById("frame-revision");
  if (!actionSlot || !replace || !status || !revision) {
    throw new Error("The volunteer page is missing a required control.");
  }

  const controller = createController(wasmExports, present);
  let presentedButton = null;

  function present(frame) {
    const restoreFocus = presentedButton !== null && doc.activeElement === presentedButton;
    const action = frame.actions[0];
    revision.textContent = `Frame ${frame.generation}`;
    status.textContent = action ? "This shift is available." : "Shift confirmed.";
    replace.disabled = !action;

    // Use a new element, not a renamed node: its command belongs to one frame.
    if (action) {
      const button = doc.createElement("button");
      button.type = "button";
      button.className = "primary";
      button.textContent = action.name;
      // Native buttons use this same click event for pointer and keyboard.
      button.addEventListener("click", () => controller.invoke(frame.generation, action.id));
      actionSlot.replaceChildren(button);
      presentedButton = button;
      if (restoreFocus) button.focus();
    } else {
      actionSlot.replaceChildren();
      presentedButton = null;
      if (restoreFocus) status.focus();
    }
  }

  replace.addEventListener("click", () => controller.replaceTarget());
  present(controller.observe());
  return controller;
}

export async function start(doc = document, win = window) {
  try {
    const embedded = doc.querySelector("#interaction-wasm");
    let bytes;
    if (embedded) {
      bytes = Uint8Array.from(atob(embedded.textContent.trim()), ch => ch.charCodeAt(0));
    } else {
      const response = await fetch(new URL("./interaction.wasm", import.meta.url));
      if (!response.ok) throw new Error(`WASM load failed (${response.status}).`);
      bytes = await response.arrayBuffer();
    }
    const { instance } = await WebAssembly.instantiate(bytes);
    const controller = mount(instance.exports, doc);
    // The synthetic replacement is a human testing control, not an agent action.
    win.volunteerDemo = Object.freeze({ observe: controller.observe, invoke: controller.invoke });
    return controller;
  } catch (error) {
    const status = doc.getElementById("shift-status");
    if (status) status.textContent = "The interactive demo could not start. Open it through a local HTTP server.";
    throw error;
  }
}

if (typeof document !== "undefined" && typeof window !== "undefined") {
  void start().catch(error => console.error(error));
}
