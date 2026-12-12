# Named and this member update references

A bounded syntax header admits prefix/postfix increment and decrement on existing member
chains rooted at a lexical name or this. The original receiver and key expression each
execute once. A final computed key retains its raw JS value; Chromium is allowed to
coerce it at separate Get and Put jobs, including observable conversion to a
different name after ToNumeric. ToNumeric supports true arbitrary-precision BigInt;
postfix returns the actual converted old value, prefix the new value. The existing
ordinary Set path keeps the correct inherited setter receiver and strict versus
sloppy failure. Null base evaluates the key expression but fails before key
coercion. Abrupt get, numeric conversion or set does not report a successful update.

The receipt does not extend arbitrary call-result, optional-chain, private, super,
or new.target update syntax. Four pinned stock originals expect an object's key
conversion to be called once. Both actual Chromium and this implementation run it
twice for those inputs. All eight disagreement modes were repeated as untouched
classic scripts (not eval) with stock Test262 assertions and received Test262Error
in Chromium; these disagreements are not scored. The standalone 170-mode
classic-script cross-check agreed with the replay's positive/expected-negative
classification. Thirty parse-negative originals were already accepted as exact
SyntaxError and four unsupported new.target originals remain explicit holds; no
negative result or unrun case is counted as a new pass.

See [Update Expressions](https://tc39.es/ecma262/multipage/ecmascript-language-expressions.html#sec-update-expressions),
[Reference Records and PutValue](https://tc39.es/ecma262/multipage/ecmascript-data-types-and-values.html#sec-reference-record-specification-type),
and [ToNumeric](https://tc39.es/ecma262/multipage/abstract-operations.html#sec-tonumeric).
