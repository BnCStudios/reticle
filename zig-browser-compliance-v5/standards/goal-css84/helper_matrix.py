"""Project a bounded grammar of static WPT helper matrices without executing JS."""
from __future__ import annotations
import re

TOKEN = re.compile(r'''
    \s+ | //[\S \t]* | /\*[\s\S]*?\*/ |
    "(?:[^"\\\r\n]|\\.)*" | '(?:[^'\\\r\n]|\\.)*' |
    `(?:[^\`\\\r\n]|\\.)*` |
    [A-Za-z_$][A-Za-z0-9_$]* | [0-9]{1,3} | === | !== | [()\[\]{},;=+.<?:]
''', re.X)
IDENT = re.compile(r'[A-Za-z_$][A-Za-z0-9_$]*\Z')
ALLOWED = {'test_valid_value','test_invalid_value','test_computed_value'}
RESERVED = ALLOWED | {'undefined','if','else','const','let','for','function','of',
                      'return','while','this','window','document','eval','null','true','false'}
HOLE = re.compile(r'\$\{([A-Za-z_$][A-Za-z0-9_$]*)\}')
LIMIT = 4096
MISSING = object()

class Refusal(ValueError):
    pass


def decode_template(raw):
    """Decode a static JS template segment, not an interpolated expression."""
    out=[]
    i=0
    while i<len(raw):
        ch=raw[i];i+=1
        if ch!="\\":
            out.append(ch);continue
        if i==len(raw):raise Refusal("unproved_matrix_template_escape")
        esc=raw[i];i+=1
        if esc in ("\\",'"',"'","`"):
            out.append(esc)
        elif esc in "nrtbfv":
            out.append(dict(zip("nrtbfv","\n\r\t\b\f\v"))[esc])
        elif esc in "ux":
            count=4 if esc=="u" else 2
            text=raw[i:i+count]
            if len(text)!=count or not re.fullmatch("[0-9a-fA-F]+",text):
                raise Refusal("unproved_matrix_template_unicode")
            out.append(chr(int(text,16)));i+=count
        else:
            raise Refusal("unproved_matrix_template_escape")
    try:
        value="".join(out).encode("utf-16-le","surrogatepass").decode("utf-16-le")
    except UnicodeError as exc:
        raise Refusal("unproved_matrix_template_unicode") from exc
    if "\0" in value:raise Refusal("matrix_string_limit")
    return value

class Parser:
    def __init__(self, raw, decode):
        self.tokens=[]; self.linebreak=[]; self.index=0; self.decode=decode
        pos=0; last=0
        while pos<len(raw):
            m=TOKEN.match(raw,pos)
            if m is None:
                raise Refusal("unproved_matrix_token")
            text=m[0]
            if not text.isspace() and not text.startswith(("//","/*")):
                self.tokens.append(text)
                self.linebreak.append(any(x in raw[last:pos] for x in "\r\n\u2028\u2029"))
                last=m.end()
            if len(self.tokens)>LIMIT:
                raise Refusal("matrix_token_limit")
            pos=m.end()
    def peek(self):
        return self.tokens[self.index] if self.index<len(self.tokens) else ""
    def take(self, wanted=None):
        tok=self.peek()
        if not tok or wanted is not None and tok!=wanted:
            raise Refusal("unproved_matrix_syntax")
        self.index+=1
        return tok
    def maybe(self, tok):
        if self.peek()==tok:
            self.take(tok); return True
        return False
    def terminator(self):
        if self.maybe(';') or not self.peek() or self.peek()=='}':
            return
        if self.linebreak[self.index] and IDENT.fullmatch(self.peek()):
            return
        raise Refusal("matrix_unsupported_statement_terminator")
    def ident(self, binding=False):
        tok=self.take()
        if not IDENT.fullmatch(tok) or binding and tok in RESERVED:
            raise Refusal("unproved_matrix_identifier")
        return tok
    def items(self, read, stop):
        out=[]
        while self.peek()!=stop:
            out.append(read())
            if not self.maybe(","):
                break
        self.take(stop)
        return tuple(out)
    def expr(self, depth=0):
        if depth>12:
            raise Refusal("matrix_expression_depth")
        def item():
            tok=self.take()
            if tok in ('[','('):
                if tok=='[':
                    return ('array',self.items(lambda:self.expr(depth+1),']'))
                node=self.expr(depth+1); self.take(')');return node
            if tok.startswith(('"',"'")):
                return ('value',self.decode(tok))
            if tok.startswith('`'):
                text=tok[1:-1]
                if '${' in HOLE.sub('',text):
                    raise Refusal("unproved_matrix_template")
                return ('template',text)
            if tok.isascii() and tok.isdigit():
                if len(tok)>1 and tok.startswith("0"):raise Refusal("matrix_numeric_literal")
                return ('value',int(tok))
            if not IDENT.fullmatch(tok):
                raise Refusal("unproved_matrix_expression")
            node=('name',tok)
            if self.maybe('['):
                num=self.take()
                if not num.isascii() or not num.isdigit() or len(num)>1 and num.startswith("0"):
                    raise Refusal("unproved_matrix_index")
                node=('index',node,int(num)); self.take(']')
            return node
        node=item()
        for _ in range(12):
            if not self.maybe('+'):break
            node=('plus',node,item())
        if self.maybe('?'):
            if node[0]!='name':raise Refusal("matrix_nonparam_condition")
            yes=self.expr(depth+1); self.take(':'); no=self.expr(depth+1)
            node=('if_expr',node,yes,no)
        return node
    def stmt(self, depth=0):
        if depth>12:
            raise Refusal("matrix_statement_depth")
        tok=self.peek()
        if self.maybe('{'):
            out=[]
            while not self.maybe('}'):
                out.append(self.stmt(depth+1))
            return ('block',tuple(out))
        if tok in ('const','let'):
            self.take(); name=self.ident(True); self.take('='); node=self.expr();self.terminator()
            return ('binding',name,node)
        if self.maybe('function'):
            if depth!=0:
                raise Refusal("matrix_no_nested_function")
            name=self.ident(True);self.take('(')
            args=self.items(lambda:self.ident(True),')')
            if self.peek()!='{':
                raise Refusal("matrix_function_requires_block")
            return ('function',name,args,self.stmt(depth+1))
        if self.maybe('for'):
            self.take('(')
            if self.take() not in ('const','let'):
                raise Refusal("unproved_matrix_iteration")
            names=self.items(lambda:self.ident(True),']') if self.maybe('[') else self.ident(True)
            self.take('of'); seq=self.expr();self.take(')')
            return ('for',names,seq,self.stmt(depth+1))
        if self.maybe('if'):
            self.take('(')
            if self.peek()=='arguments':
                self.take('arguments'); self.take('.'); self.take('length'); self.take('<')
                limit=self.take(); self.take(')')
                if limit not in ('1','2','3','4'):raise Refusal("matrix_argument_default")
                dst=self.ident(True); self.take('='); src=self.ident(True); self.terminator()
                return ('default_arg',int(limit),dst,src)
            left=self.expr(); op=self.take(); right=self.expr(); self.take(')')
            if op not in ('===','!==') or right!=('name','undefined'):
                raise Refusal("unproved_matrix_branch")
            yes=self.stmt(depth+1); no=self.stmt(depth+1) if self.maybe('else') else None
            return ('if',left,op,yes,no)
        name=self.ident()
        self.take('(')
        args=self.items(self.expr,')')
        self.terminator()
        return ('call',name,args)
    def parse(self):
        rows=[]
        while self.peek():
            rows.append(self.stmt())
        return rows

def project(raw,decode):
    ast=Parser(raw,decode).parse()
    functions={}; calls=[]; steps=0
    def ev(n,env):
        nonlocal steps
        steps+=1
        if steps>4*LIMIT:
            raise Refusal("matrix_work_limit")
        opcode=n[0]
        if opcode=='value':
            return n[1]
        if opcode=='name':
            if n[1]=='undefined': return MISSING
            if n[1] not in env: raise Refusal("matrix_unbound_name")
            return env[n[1]]
        if opcode=='array':
            return tuple(ev(i,env) for i in n[1])
        if opcode=='index':
            arr=ev(n[1],env)
            if not isinstance(arr,tuple):raise Refusal("matrix_non_array_index")
            return arr[n[2]] if n[2]<len(arr) else MISSING
        if opcode=='if_expr':
            predicate=ev(n[1],env)
            if predicate is not MISSING and not isinstance(predicate,str):
                raise Refusal("matrix_non_string_condition")
            return ev(n[2] if predicate is not MISSING and predicate else n[3],env)
        if opcode=='template':
            def replace(m):
                v=ev(('name',m[1]),env)
                if not isinstance(v,(str,int)):raise Refusal("matrix_template_value")
                return str(v)
            raw=n[1];off=0;parts=[]
            for m in HOLE.finditer(raw):
                parts.extend((decode_template(raw[off:m.start()]),replace(m)))
                off=m.end()
            parts.append(decode_template(raw[off:]))
            out="".join(parts)
        else:
            a,b=ev(n[1],env),ev(n[2],env)
            if not (isinstance(a,str) or isinstance(b,str)) or not all(isinstance(x,(str,int)) for x in (a,b)):
                raise Refusal("matrix_plus_type")
            out=str(a)+str(b)
        if len(out.encode())>8192:raise Refusal("matrix_string_limit")
        return out
    def run(node,env,depth=0):
        nonlocal steps
        steps+=1
        if steps>4*LIMIT or depth>16:
            raise Refusal("matrix_work_limit")
        op=node[0]
        if op=='block':
            local=dict(env)
            for n in node[1]:run(n,local,depth+1)
        elif op=='binding':
            if node[1] in env or node[1] in functions:raise Refusal("matrix_shadowing")
            env[node[1]]=ev(node[2],env)
        elif op=='function':
            _,name,args,body=node
            if name in functions or name in env or len(set(args))!=len(args):raise Refusal("matrix_shadowing")
            functions[name]=(args,body)
        elif op=='for':
            _,names,expr,body=node
            sequence=ev(expr,env)
            if not isinstance(sequence,tuple):raise Refusal("matrix_non_array_loop")
            if isinstance(names,str):
                names=(names,); sequence=tuple((x,) for x in sequence)
            if len(set(names))!=len(names) or any(i in env or i in functions for i in names):
                raise Refusal("matrix_shadowing")
            for row in sequence:
                if not isinstance(row,tuple) or len(row)>len(names):raise Refusal("matrix_destructure")
                additions={name:row[i] if i<len(row) else MISSING for i,name in enumerate(names)}
                run(body,{**env,**additions},depth+1)
        elif op=='default_arg':
            _,bound,dst,src=node
            if "@args" not in env or dst not in env.get("@params",()) or src not in env.get("@params",()):
                raise Refusal("matrix_argument_default")
            if env["@args"]<bound:
                if env[dst] is not MISSING or env[src] is MISSING:
                    raise Refusal("matrix_argument_default")
                env[dst]=env[src]
        elif op=='if':
            _,left,cond,yes,no=node
            branch=yes if (ev(left,env) is MISSING)==(cond=='===') else no
            if branch is not None:run(branch,dict(env),depth+1)
        else:
            _,name,args=node
            values=tuple(ev(x,env) for x in args)
            if name in ALLOWED:
                if len(calls)>=1024:raise Refusal("matrix_call_limit")
                calls.append((name,values))
            else:
                if name not in functions:raise Refusal("unproved_matrix_call")
                params,body=functions[name]
                if len(params)<len(values) or any(k in globals_ or k in functions for k in params):raise Refusal("matrix_parameters")
                variables={k:values[i] if i<len(values) else MISSING for i,k in enumerate(params)}
                run(body,{**globals_,**variables,"@args":len(values),"@params":params},depth+1)
    globals_={}
    # JS declarations are hoisted; validate all function syntax before calling.
    for node in ast:
        if node[0]=='function':run(node,globals_)
    for node in ast:
        if node[0]!='function':run(node,globals_)
    if not calls:raise Refusal("matrix_no_helper_calls")
    return calls
