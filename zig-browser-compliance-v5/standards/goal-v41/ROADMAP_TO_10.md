# Standalone Test262: the route to 10%

**Milestone:** at least 5,384 unique verified source files from the fixed 53,832 standalone Test262 files at revision 169bb1606b2fa39589677883e833eb5ebf210cd9. Support fixtures and duplicate mode runs are not files in the numerator. A passing file must match pinned Chromium in every mode required by the profile; rejection alone is not credit for a negative test unless the expected error and phase agree.

## Where the next large groups actually are

These are pinned inventory counts, not claims of pass potential in one implementation:

| Family | Files on this pin | What it needs |
|---|---:|---|
| Array.prototype | 2,813 | Real array storage/holes/length, indexed property semantics, callback functions |
| String.prototype | 1,073 | All UTF-16 units as values, object/receiver coercion, property and regex behavior |
| Object literal expressions | 1,170 | Own properties, computed names, object identity, getters and methods |
| Object.defineProperty / defineProperties | 1,763 | Real descriptors, flags, redefinition rules, array invariants, property-key conversion |
| Classes, expressions plus statements | 8,528 | Prototype identity, callable/constructable values, lexical environments and class semantics |

## Work in this order

1. **Bounded arrays and ordinary objects.** Put explicit handles behind Zig's Value type, with identity, the distinction between a missing index and an undefined value, own properties, and no new host-object visibility. Journal writes and allocations in the existing transaction so a failed script does not leak live handles or mutate the last accepted state. Prove native side effects and negative boundaries. Open a closed literal-and-property Test262 profile.
2. **Function values and lexical environments.** Add scoped callbacks, real lexical capture and explicit call receivers on the same bounded heap. Use direct Array methods to prove callback order, early return, and mutations to the array. Keep native resource limits distinct from JS exceptions.
3. **Descriptors and the prototype lookup boundary.** Implement ordinary descriptor transitions before generic class behavior; test property enumeration order and Array length/descriptors from exact fixtures. Add only reviewed official Test262 helpers behind justified contracts, not entire unknown harness lists.
4. **Finish UTF-16 primitive coverage.** The current UTF-8 engine can return numeric surrogate units but cannot store isolated surrogates in a string value. Represent those values internally without allowing invalid UTF-8 at DOM/host boundaries. Then establish generic string receivers, unboxed and boxed strings, without treating coercion or exception tests as primitive fixtures.
5. **Widen complete families, measure and repeat.** Rank included files by genuine passes and excluded files by first missing feature. Favor reusable semantics that recover many independent exact fixtures. Keep authored behavior checks, official file results, unrun scope and reference disagreement separately visible.

Specifications: [Array and ordinary object behavior](https://tc39.es/ecma262/multipage/ordinary-and-exotic-objects-behaviours.html) and [ECMAScript text processing](https://tc39.es/ecma262/multipage/text-processing.html).
