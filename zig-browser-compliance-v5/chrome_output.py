"""Parse one exact authored <pre id> from Chromium --dump-dom output."""
from html.parser import HTMLParser

class RootPre(HTMLParser):
    def __init__(self, identifier):
        super().__init__(convert_charrefs=True)
        self.identifier=identifier
        self.matches=0
        self.active=False
        self.parts=[]
    def handle_starttag(self,tag,attrs):
        if tag=="pre" and dict(attrs).get("id")==self.identifier:
            self.matches+=1
            self.active=True
    def handle_endtag(self,tag):
        if tag=="pre":
            self.active=False
    def handle_data(self,data):
        if self.active:
            self.parts.append(data)

def parse_pre(document,identifier):
    p=RootPre(identifier)
    p.feed(document)
    if p.matches!=1 or p.active:
        raise ValueError("Missing, duplicate or incomplete Chromium capture element")
    return "".join(p.parts)
