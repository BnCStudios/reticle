"""Negative controls only, separate from the unchanged Chromium comparison."""
import subprocess

from owned_inline_journey import base, command, older, pinned, rendered_link
from product_journey import CASES, CSS, JS, START, check, digest, document, receive


def controls(args):
    results = {}
    with older() as (port, requests, assets, routes):
        landing = "/docs/alternate.html"
        # An independently authored local script, not an injected listener.
        source = (b'const a=document.getElementById("target");a.textContent="Active";'
                  b'a.addEventListener("click",()=>{a.href="alternate.html";});')
        routes[JS] = ("text/javascript", source)
        pin = ["--owned-classic-script", JS, digest(source), str(len(source))]

        def start(script=CASES["external"]):
            html = document("Next", script)
            routes[START] = ("text/html", html)
            return pinned(args, port, {**assets, START: digest(html)}, landing, CSS)

        def refuse(test, cmd, expected, error):
            requests.clear()
            run = subprocess.run(cmd, input=b"", capture_output=True, timeout=8)
            check(run.returncode == 1 and not run.stdout and error.encode() in run.stderr
                  and requests == expected, (test, run.returncode, run.stderr, requests))
            results[test] = {"error": error, "requests": requests.copy(), "stdout_bytes": len(run.stdout)}

        cmd = start()
        before = [START, CSS]
        fetched = before + [JS]
        refuse("missing_authority", cmd, before, "InlineMarkup")
        for name, path in (("document_alias", START), ("stylesheet_alias", CSS),
                           ("destination_alias", landing), ("directory", "/docs/"),
                           ("reserved", "/.captured-foreign-css/script")):
            refuse(name, cmd + [pin[0], path] + pin[2:], [], "InvalidOwnedScriptRoute")
        for path in ("../app.js", "/docs/../app.js", "/docs/app.js?x=1", "//other/app.js"):
            refuse("path:" + path, cmd + [pin[0], path] + pin[2:], [], "InvalidNavigationPath")
        for size in ("0", "8193"):
            refuse("size:" + size, cmd + pin[:-1] + [size], [], "InvalidOwnedScriptRoute")
        refuse("two_pins", cmd + pin + pin, [], "InvalidOwnedScriptRoute")
        refuse("invalid_digest", cmd + pin[:2] + ["xyz", pin[-1]], [], "InvalidOwnedJourneyDigest")
        refuse("wrong_path", cmd + [pin[0], "/docs/b.js"] + pin[2:], before, "InvalidOwnedScriptRoute")
        refuse("wrong_digest", cmd + pin[:2] + ["0" * 64, pin[-1]], fetched, "ScriptIntegrityMismatch")
        for size in (len(source) - 1, len(source) + 1):
            refuse("wrong_length:" + str(size), cmd + pin[:-1] + [str(size)], fetched, "InvalidOwnedScriptResponse")
        for mime in ("text/plain", "application/json", "text/javascript; charset=utf-16"):
            routes[JS] = (mime, source)
            refuse("mime:" + mime, cmd + pin, fetched, "InvalidOwnedScriptMediaType")
        routes[JS] = ("text/javascript", source)
        for name, script in (("inline_with_pin", CASES["inline"]),
                             ("extra_tag", CASES["external"] + "<script></script>"),
                             ("extra_element", CASES["external"] + "<span></span>"),
                             ("nonempty", '<script src="app.js">0</script>'),
                             ("async", '<script async src="app.js"></script>'),
                             ("module", '<script type="module" src="app.js"></script>'),
                             ("duplicate", '<script src="app.js" src="app.js"></script>')):
            refuse(name, start(script) + pin, before, "InlineMarkup")
        cmd = start()
        requests.clear()
        with subprocess.Popen(base(args, port), stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            first = receive(child)
            check(rendered_link(first)["link"][0] == "Next" and requests == before, first)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "unowned exit")
            results["default_inert"] = True
        requests.clear()
        with subprocess.Popen(cmd + pin, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            first = receive(child)
            check(rendered_link(first)["link"][0] == "Active" and requests == fetched, first)
            landed = command(child, first, "activate", id=first["frame"]["actions"][0]["id"])
            check(landed["path"] == landing, landed)
            routes[JS] = ("text/javascript", source.replace(b"Active", b"Edited"))
            refused = command(child, landed, "back")
            check(refused.get("error") == "ScriptIntegrityMismatch", refused)
            check(receive(child, {"command": "current"}) == landed, "failed Back changed publication")
            routes[JS] = ("text/javascript", source)
            back = command(child, landed, "back")
            check(back["revision"] == landed["revision"] + 1 and rendered_link(back) == rendered_link(first), back)
            check(requests == fetched + [landing, CSS] + fetched * 2, requests)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "retried Back exit")
            results["changed_script_back_retains_frame_then_retries"] = True
    return results
