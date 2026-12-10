#!/usr/bin/env python3
"""Independent static start-tag census, not native parser or score."""
import argparse
from hashlib import sha256
from html.parser import HTMLParser
import json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('original',type=Path)
a=p.parse_args()
raw=a.original.read_bytes()
digest=sha256(raw).hexdigest()
assert digest=='b890ae4c09e3bd5d5b842d2b1008a34f3ada01c6be89663d78b46510f52d7716'
class Census(HTMLParser):
    def __init__(self):
        super().__init__()
        self.elements=0
        self.slots=0
        self.per_element=0
        self.first=None
    def handle_starttag(self,name,attrs):
        keys={k.casefold() for k,_ in attrs}
        if self.first is None and self.slots<=2048<self.slots+len(keys):
            self.first=dict(line=self.getpos()[0],column=self.getpos()[1],tag=name,prior_slots=self.slots,attribute_names=sorted(keys))
        self.elements+=1
        self.slots+=len(keys)
        self.per_element=max(self.per_element,len(keys))
c=Census()
c.feed(raw.decode('utf-8'))
assert (c.elements,c.slots,c.per_element)==(1115,2055,12)
print(json.dumps(dict(schema=1,url='https://www.mozilla.org/en-US/',html_sha256=digest,
    scope='Independent source start-tag census. Not a native parser, iframe execution or DOM mutation.',
    elements=c.elements,unique_attributes=c.slots,max_per_element=c.per_element,
    first_source_tag_exceeding_2048_slots=c.first),indent=2))
