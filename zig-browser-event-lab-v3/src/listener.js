/** Trusted fixture embedded at Zig build time; not page-provided JavaScript. */
const [revisionRaw, targetRaw, input, budgetRaw] = process.argv.slice(1);
const revision = Number(revisionRaw);
const target = Number(targetRaw);
const budget = Number(budgetRaw);
if (revision !== 1 || target !== 7 || !["keyboard", "pointer", "agent"].includes(input) || !Number.isInteger(budget) || budget < 0 || budget > 6) {
  throw new Error("Invalid activation from fixture driver");
}

const controller = new EventTarget();
const steps = [];
let sealed = false;
const finish = status => {
  sealed = true;
  process.stdout.write(JSON.stringify({revision, target, input, status, steps}) + "\n");
};
const append = (phase, effect) => {
  if (sealed) return false;
  if (steps.length >= budget) {
    finish("work_limit");
    return false;
  }
  steps.push({phase, effect});
  return true;
};

controller.addEventListener("activate", ({detail}) => {
  if (detail.revision !== 1 || detail.target !== 7 || detail.input !== input) {
    throw new Error("Unexpected event detail");
  }
  if (!append("listener", "begin")) return;
  queueMicrotask(() => append("microtask", "prepare"));
  Promise.resolve().then(() => append("promise_reaction", "stage"));
  setImmediate(() => {
    if (!append("next_task", "finalize")) return;
    queueMicrotask(() => {
      if (append("task_microtask", "commit")) finish("complete");
    });
  });
}, {once: true});
controller.dispatchEvent(new CustomEvent("activate", {
  detail: Object.freeze({revision, target, input})
}));
append("dispatch_return", "none");
