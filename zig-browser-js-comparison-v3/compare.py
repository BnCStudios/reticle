#!/usr/bin/env python3
"""Compare two native JS embeddings using fixed, trusted local literals only."""
import argparse
import ctypes as c
import hashlib
import json
import platform

# These are the only programs this tool can execute. Nothing is loaded from
# files, arguments, the network, stdin, an HTML document, or an environment var.
EVENT_MODEL = """
var fixtureLog = [];
function fixtureListener(name) { fixtureLog.push("listener:" + name); }
function fixtureDispatch(name) {
    fixtureLog.push("enter:" + name);
    try { fixtureListener(name); }
    finally { fixtureLog.push("leave:" + name); }
}
fixtureDispatch("confirm");
JSON.stringify(fixtureLog);
"""
CAPABILITIES = """
JSON.stringify({
    promise: typeof Promise,
    document: typeof document,
    event_target: typeof EventTarget,
    queue_microtask: typeof queueMicrotask,
    timer: typeof setTimeout,
    fetch: typeof fetch,
    require: typeof require
});
"""
SCHEDULING_INIT = """
var fixtureTurns = ["sync"];
if (typeof Promise === "function") {
    Promise.resolve().then(function () { fixtureTurns.push("microtask"); });
}
JSON.stringify(fixtureTurns);
"""
SCHEDULING_READ = "JSON.stringify(fixtureTurns);"
STATE_SEED = "var fixtureValue = 'saved'; JSON.stringify(fixtureValue);"
STATE_READ = "JSON.stringify(typeof fixtureValue);"
EXCEPTION = "throw new Error('controlled fixture exception');"
RECOVERY = "JSON.stringify(2 + 3);"
FIXTURES = (EVENT_MODEL, CAPABILITIES, SCHEDULING_INIT, SCHEDULING_READ,
            STATE_SEED, STATE_READ, EXCEPTION, RECOVERY)


class EngineError(RuntimeError):
    """An engine surfaced a JavaScript evaluation exception."""


def bind(lib, name, returns, *args):
    function = getattr(lib, name)
    function.restype = returns
    function.argtypes = args
    return function


class Realm:
    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


class Jsc(Realm):
    soname = "libjavascriptcoregtk-4.1.so.0"

    def __init__(self):
        lib = c.CDLL(self.soname)
        ptr = c.c_void_p
        self._release = bind(lib, "JSGlobalContextRelease", None, ptr)
        self._new_string = bind(lib, "JSStringCreateWithUTF8CString", ptr, c.c_char_p)
        self._release_string = bind(lib, "JSStringRelease", None, ptr)
        self._evaluate = bind(lib, "JSEvaluateScript", ptr, ptr, ptr, ptr, ptr, c.c_int, c.POINTER(ptr))
        self._to_string = bind(lib, "JSValueToStringCopy", ptr, ptr, ptr, c.POINTER(ptr))
        self._size = bind(lib, "JSStringGetMaximumUTF8CStringSize", c.c_size_t, ptr)
        self._text = bind(lib, "JSStringGetUTF8CString", c.c_size_t, ptr, ptr, c.c_size_t)
        create = bind(lib, "JSGlobalContextCreate", ptr, ptr)
        self.ctx = create(None)
        if not self.ctx:
            raise RuntimeError("JSGlobalContextCreate failed")

    def close(self):
        self._release(self.ctx)

    def text(self, value):
        if not value:
            raise RuntimeError("missing JavaScriptCore value")
        exc = c.c_void_p()
        js = self._to_string(self.ctx, value, c.byref(exc))
        if not js or exc.value:
            raise RuntimeError("JavaScriptCore string conversion failed")
        try:
            cap = self._size(js)
            if not 1 <= cap <= 65536:
                raise RuntimeError("unexpected fixture string size")
            result = c.create_string_buffer(cap)
            if not self._text(js, result, cap):
                raise RuntimeError("JavaScriptCore string read failed")
            return result.value.decode()
        finally:
            self._release_string(js)

    def evaluate(self, source):
        if source not in FIXTURES:
            raise ValueError("only known fixture source is evaluated")
        js = self._new_string(source.encode())
        if not js:
            raise RuntimeError("JavaScriptCore input string creation failed")
        exc = c.c_void_p()
        try:
            value = self._evaluate(self.ctx, js, None, None, 1, c.byref(exc))
            if exc.value:
                raise EngineError(self.text(exc.value))
            return self.text(value)
        finally:
            self._release_string(js)


class Duktape(Realm):
    soname = "libduktape.so.207"

    def __init__(self):
        lib = c.CDLL(self.soname)
        ptr = c.c_void_p
        self._release = bind(lib, "duk_destroy_heap", None, ptr)
        self._get_global = bind(lib, "duk_get_global_string", c.c_uint, ptr, c.c_char_p)
        self._input = bind(lib, "duk_push_string", ptr, ptr, c.c_char_p)
        self._pcall = bind(lib, "duk_pcall", c.c_int, ptr, c.c_int)
        self._text = bind(lib, "duk_safe_to_lstring", ptr, ptr, c.c_int, c.POINTER(c.c_size_t))
        self._set_top = bind(lib, "duk_set_top", None, ptr, c.c_int)
        create = bind(lib, "duk_create_heap", ptr, ptr, ptr, ptr, ptr, ptr)
        self.ctx = create(None, None, None, None, None)
        if not self.ctx:
            raise RuntimeError("duk_create_heap failed")

    def close(self):
        self._release(self.ctx)

    def evaluate(self, source):
        if source not in FIXTURES:
            raise ValueError("only known fixture source is evaluated")
        try:
            if not self._get_global(self.ctx, b"eval"):
                raise RuntimeError("Duktape default evaluator missing")
            self._input(self.ctx, source.encode())
            failed = self._pcall(self.ctx, 1)
            size = c.c_size_t()
            text = self._text(self.ctx, -1, c.byref(size))
            if not text or size.value > 65536:
                raise RuntimeError("unexpected fixture string size")
            result = c.string_at(text, size.value).decode()
            if failed:
                raise EngineError(result)
            return result
        finally:
            self._set_top(self.ctx, 0)


def observe(realm_type):
    with realm_type() as source, realm_type() as fresh:
        def run(fixture):
            return json.loads(source.evaluate(fixture))

        events = run(EVENT_MODEL)
        capabilities = run(CAPABILITIES)
        scheduled = run(SCHEDULING_INIT)
        later = run(SCHEDULING_READ)
        seeded = run(STATE_SEED)
        follow_up = run(STATE_READ)
        fresh_value = json.loads(fresh.evaluate(STATE_READ))
        try:
            source.evaluate(EXCEPTION)
        except EngineError as exc:
            exception_reported = "controlled fixture exception" in str(exc)
        else:
            exception_reported = False
        recovered = run(RECOVERY)

    checks = {
        "ordered_fixture_callback": events == ["enter:confirm", "listener:confirm", "leave:confirm"],
        "fresh_realm_has_no_fixture_global": seeded == "saved" and follow_up == "string" and fresh_value == "undefined",
        "exception_reported_and_next_eval_succeeds": exception_reported and recovered == 5,
        "browser_host_globals_absent": all(capabilities[name] == "undefined" for name in
                                           ("document", "event_target", "queue_microtask", "timer", "fetch", "require")),
    }
    return {
        "status": "verified" if all(checks.values()) else "mismatch",
        "library": realm_type.soname,
        "checks": checks,
        "callback_trace": events,
        "fresh_realm_fixture_value_type": fresh_value,
        "globals": capabilities,
        "schedule": {"same_evaluation": scheduled, "next_evaluation": later},
    }


def collect():
    observations = {}
    for name, realm in (("javascriptcore", Jsc), ("duktape", Duktape)):
        try:
            observations[name] = observe(realm)
        except (OSError, AttributeError) as exc:
            observations[name] = {
                "status": "unavailable", "library": realm.soname, "reason": type(exc).__name__,
            }
        except (RuntimeError, TypeError, ValueError) as exc:
            observations[name] = {
                "status": "error", "library": realm.soname, "reason": type(exc).__name__,
            }
    return {
        "schema": 1,
        "host": {"system": platform.system(), "machine": platform.machine()},
        "fixture_sha256": hashlib.sha256(json.dumps(FIXTURES, ensure_ascii=True).encode()).hexdigest(),
        "boundary": "native C embedding from Python; fixed source literals",
        "production_choice": None,
        "engines": observations,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.parse_args()
    report = collect()
    print(json.dumps(report, indent=2))
    return 0 if all(engine["status"] == "verified" for engine in report["engines"].values()) else 2


if __name__ == "__main__":
    raise SystemExit(main())
