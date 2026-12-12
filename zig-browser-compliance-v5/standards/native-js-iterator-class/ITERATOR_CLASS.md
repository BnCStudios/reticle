# Iterator records and class accessor definitions

ECMAScript models callable objects as objects even when a VM stores them in a
distinct value variant. The direct iterator `next` and `return` reads and the
iterator result's `done` and `value` now keep that receiver identity and use the
ordinary callable property path. The old native fast path still runs only for
actual heap iterator slots. A cached next method is read once; done is read
before value and completion never reads value. Direct join/includes/toArray
and the terminal callback operations admit callable receivers. Deferred
wrapper/concat/zip ownership remains separately bounded.

Class methods now recognize named/computed accessor definitions on the class
or instance prototype. Keys evaluate once in language order, getter/setter
pairs merge through the normal descriptor store, descriptors are not
enumerable, names use the existing computed property naming, and arity
and forbidden constructor/static keys are evaluated as syntax or runtime
errors as appropriate. Object literals reuse the same descriptor/arity lane
but remain enumerable. Static class own/inherited lookups preserve the receiver
and fall through to normal Function.prototype lookup. Actual iterator methods
reflect that parent without changing mutation privileges.

See [MethodDefinitions](https://tc39.es/ecma262/multipage/ecmascript-language-functions-and-classes.html#sec-method-definitions),
[Class Definitions](https://tc39.es/ecma262/multipage/ecmascript-language-functions-and-classes.html#sec-class-definitions),
[GetIteratorDirect](https://tc39.es/ecma262/multipage/abstract-operations.html#sec-getiteratordirect),
[IteratorClose](https://tc39.es/ecma262/multipage/abstract-operations.html#sec-iteratorclose), and
[Iterator.prototype.join](https://tc39.es/ecma262/multipage/control-abstraction-objects.html#sec-iterator.prototype.join).

Pinned Chromium and native fixtures distinguish separator conversion before
next lookup, abrupt conversion with the original throw preserved through
return, abrupt iterator-protocol reads without return, and early normal close
with callable receivers/results. Standard class syntax errors and genuine
Reflect.construct with admitted versus nonconstructible newTarget were
checked independently.

The selected original corpus excludes the already credited ledger IDs; its native
observations are exact strict/sloppy required modes on the original source.
Stock `isConstructor.js` is executed as source, not replaced by a stub. Actual
runtime gains and verified existing behavior are counted separately. Results
are language-level only. Generator syntax, class fields/private methods/super
expansion, arbitrary protocol dispatch and output/resource cap changes are
out-of-scope. The pinned Chrome does not expose iterator chunks/windows;
no credit was taken for those proposals.

The combined receipt is relative to the published ISO Date predecessor. Its
verifier reconstructs the exact previous source (rather than relabeling an
older executable). Both original-family ledgers and all prior ISO cases are
in the retained-mode accounting. To audit repeated authored runs, pass the
already built pure VM harness and exact Chromium executable explicitly:

```sh
python3 authored.py --baseline "$previous" --candidate "$candidate" \
  --chromium "$pinned_chrome" --output authored-repeat.json
python3 negative_controls.py --candidate "$candidate" --chromium "$pinned_chrome" \
  --output negatives-repeat.json
```
