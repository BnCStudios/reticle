"""Replay complete pinned CSSOM property and background testharness files."""
import argparse
import importlib.util
from pathlib import Path
import re
import sys

parser = argparse.ArgumentParser(add_help=False)
parser.add_argument("--standards", type=Path, required=True)
setup, _ = parser.parse_known_args()
source = setup.standards / "goal-css88/cssom-state/replay.py"
module = importlib.util.spec_from_file_location("prior", source)
prior = importlib.util.module_from_spec(module)
module.loader.exec_module(prior)

FORMS = {
    "style-background-position-longhands.html": "2fcd4776b07c707022ff2915abb75b0b9198b022",
    "style-background-position.html": "98b9c7870922bc304b169ccac4eeed7e93707c67",
    "style-background-repeat.html": "edce0cd3daf24f19adc8a810f4b02b9b2fd28ccd",
    "style-background-shorthand-overwrite.html": "c0039a636b7c2af2928da0042dcb642ee285c584",
    "style-color.html": "3309c0cf68f1f7cf4f7bcd363179b3291d2953a6",
    "style-backgroundcolor-oklch.html": "b94fe5e8d71cb3a5cdbf16cd3ca2e311dd084454",
    "style-backgroundimage-lineargradient.html": "0e72dfb22729a89851ccf25c608979e9053d42a5",
    "serialize-whitespace.html": "086df39f2f62ac68922af5ef940edaa13f73d692",
}

expected_count = {
    "style-background-position-longhands.html": 3,
    "style-background-position.html": 7,
    "style-background-repeat.html": 3,
    "style-background-shorthand-overwrite.html": 4,
    "style-color.html": 4,
    "style-backgroundcolor-oklch.html": 1,
    "style-backgroundimage-lineargradient.html": 1,
    "serialize-whitespace.html": 1,
}
def cases(filename, tests, body, raw):
    assert len(tests) == expected_count[filename]
    rows = []
    for name, code in tests:
        if filename == "style-background-shorthand-overwrite.html":
            query = re.fullmatch(
                r'\s*const div = document\.getElementById\(('+prior.J+
                r')\);\s*assert_equals\((div\.style|window\.getComputedStyle\(div\))\.backgroundPosition,\s*('+
                prior.J+r'),\s*'+prior.J+r'\);\s*', code)
            assert query, code
            element, operation, wanted = query.groups()
            selector = re.escape(prior.decode(element))
            inline = re.search(r'<div id="'+selector+r'" style="([^"]+)"></div>', raw)[1]
            request = dict(op="declarations",property="background-position",decl_actions=[dict(action="text",value=inline)])
            if operation != "div.style":
                # Stock target is an empty div in a default document; no CSS
                # outside the verified inline declarations affects its units.
                request["position_context"] = dict(em=16,rem=16)
            checks = [prior.step(request,text=prior.decode(wanted))]
        else:
            # Normalize only binding expressions proved to create or select
            # the stock native test's single isolated declaration block.
            code = re.sub(r'const div = document\.getElementById\("test"\);', '', code)
            if filename == "style-color.html":
                code, renamed = re.subn(r'const element = document\.querySelector\("#paragraph"\);', '', code)
                assert renamed == 1 and '<p id="paragraph">' in raw
                code = code.replace('element.style.', 'div.style.')
            if filename == "serialize-whitespace.html":
                code, removed = re.subn(r'const p = document\.createElement\("p"\);', '', code)
                assert removed == 1
                binding = re.search(r'const (\w+) = ('+prior.J+r');', code)
                assert binding and binding[1] == 'transform'
                code = code[:binding.start()] + code[binding.end():]
                code = re.sub(r'(?<== )transform(?=;)|(?<=, )transform(?=\))',lambda _:binding[2],code).replace('p.style.','div.style.')
            code, cleanups = re.subn(r'\bt\.add_cleanup\(\(\) => \{\s*div\.style\.(?:backgroundPosition|backgroundRepeat|cssText) = (?:null|"");\s*\}\);','',code)
            assert cleanups <= 1
            # TestHarness runs declared cleanup before following tests. Each
            # projected group starts from the same proven empty inline block.
            checks = prior.declaration_steps(code,raw,filename)
        assert len(checks) == code.count('assert_equals(')
        rows.append(dict(name=name,projected_assertions=checks))
    return rows

if __name__ == "__main__":
    prior.EXPANDED = FORMS
    prior.expanded_cases = cases
    prior.main()
