'use strict';
// Test-only parser: use Node's bundled Acorn to inspect source, never to execute it.
// Pin Acorn source bytes below in the proof; actual semantic execution is Zig and Chromium.
const Module = require('node:module');
const fs = require('node:fs');
const crypto = require('node:crypto');
const src = process.binding('natives')['internal/deps/acorn/acorn/dist/acorn'];
const bundled = new Module('pinned-bundled-acorn',module);
bundled._compile(src,'pinned-bundled-acorn');
const acorn = bundled.exports;
const pin = crypto.createHash('sha256').update(src).digest('hex');
class Refusal extends Error {}
const nope = s => {throw new Refusal(s)};
const globals = new Set('assert Test262Error Object Boolean Number String Math Array BigInt Set Map Reflect JSON Error TypeError RangeError ReferenceError SyntaxError URIError EvalError NaN Infinity undefined parseFloat parseInt isNaN isFinite'.split(' '));
const unsafe = new Set('constructor __proto__ caller callee eval Function AsyncFunction GeneratorFunction globalThis window self document parent top opener frames frameElement navigator location importScripts fetch process require XMLHttpRequest WebSocket postMessage setTimeout setInterval __zig_test262_phase_start_v16'.split(' '));
globals.add('verifyProperty');
const checkedAssert = new Set(['sameValue','notSameValue','throws']);
const own = (s,name) => {for (;s;s=s.parent)if(s.names.has(name))return true;return false};
const child = (parent, fn=false) => ({ parent, fn, names:new Set(fn ? ['arguments'] : []) });
const checkName = n => {if (typeof n !== 'string'||unsafe.has(n) || n.startsWith('__zig_'))nope('reserved_name');};
function fnScope(s) { while(s.parent&&!s.fn)s=s.parent;return s; }
function admit(root, source, propertyHelper) {
  let nodes=0, assertions=0;
  const mark=(name,s)=>{checkName(name);if(globals.has(name))nope('shadowed_global');s.names.add(name);};
  function pattern(n,s, declare){
    if(!n) return;
    if(n.type==='Identifier') {
      if(declare)mark(n.name,s);else if(!own(s,n.name))nope('free_assignment_pattern');
    } else if(n.type==='ArrayPattern'){for(const x of n.elements)pattern(x,s,declare);}
    else if(n.type==='RestElement'){pattern(n.argument,s,declare);}
    else if(n.type==='AssignmentPattern'){pattern(n.left,s,declare);}
    else if(n.type==='ObjectPattern'){for(const p of n.properties) {
      if(p.type==='RestElement')pattern(p.argument,s,declare);
      else if(p.type==='Property') pattern(p.value,s,declare);
      else nope('pattern_property');
    }} else nope('pattern');
  }
  function vars(n,s) {
    if(!n || typeof n!=='object')return;
    if(Array.isArray(n)){ for(const k of n)vars(k,s);return; }
    if(['FunctionExpression','ArrowFunctionExpression','FunctionDeclaration','ClassDeclaration','ClassExpression'].includes(n.type))return;
    if(n.type==='VariableDeclaration'&&n.kind==='var')for(const d of n.declarations)pattern(d.id,s,true);
    for(const [k,v] of Object.entries(n))if(k!=='type')vars(v,s);
  }
  function harvest(n,s){
    if(n.type==='VariableDeclaration'&&n.kind!=='var') {
      if(!['let','const'].includes(n.kind))nope('declaration_kind');
      for(const d of n.declarations)pattern(d.id,s,true);
    }
    else if(n.type==='FunctionDeclaration'){if(!n.id)nope('function_name');mark(n.id.name,s);}
  }
  function literal(n) {
    if(n.regex||!['number','string','boolean','bigint','object'].includes(typeof n.value))nope('literal_type');
    if(typeof n.value==='string'&&(unsafe.has(n.value)||n.value.startsWith('__zig_')))nope('reserved_string_key');
  }
  function property(p,s,level){
    if(!p.computed) {
      if(p.key.type==='Identifier')checkName(p.key.name);
      else if(p.key.type==='Literal')literal(p.key);
      else nope('property_shape');
    }
    else if(p.key.type==='Literal')literal(p.key);
    else nope('dynamic_object_key');
  }
  function defaults(n,s,lv){
    if(!n)return;
    switch(n.type){
      case'Identifier':return;
      case'ArrayPattern':for(const x of n.elements)defaults(x,s,lv+1);return;
      case'RestElement':defaults(n.argument,s,lv+1);return;
      case'AssignmentPattern':defaults(n.left,s,lv+1);visit(n.right,s,lv+1);return;
      case'ObjectPattern':for(const p of n.properties) {
        if(p.type==='RestElement')defaults(p.argument,s,lv+1);
        else {property(p,s,lv+1);defaults(p.value,s,lv+1);}
      } return;
      default:nope('pattern_default');
    }
  }
  function visit(n,s,level=0){
    if(!n)return;
    if(++nodes>3600||level>56)nope('tree_limit');
    const go=(x,k=s)=>visit(x,k,level+1);
    const arr=(xs,k=s)=>{for(const x of xs)go(x,k);};
    switch(n.type){
      case 'Program': vars(n,s);for(const x of n.body)harvest(x,s);arr(n.body);return;
      case 'BlockStatement': { const x=child(s);for(const j of n.body)harvest(j,x);arr(n.body,x);return; }
      case 'ExpressionStatement':go(n.expression);return;
      case 'EmptyStatement':case 'BreakStatement':case 'ContinueStatement':return;
      case 'Identifier':checkName(n.name);if(n.name==='assert'||n.name==='verifyProperty')nope('assert_as_value');if(!globals.has(n.name)&&!own(s,n.name))nope('free_name:'+n.name);return;
      case 'Literal':literal(n);return;
      case 'ArrayExpression':arr(n.elements);return;
      case 'ObjectExpression':arr(n.properties);return;
      case 'Property':property(n,s,level);if(!['init','get','set'].includes(n.kind))nope('property_kind');go(n.value);return;
      case 'SpreadElement':go(n.argument);return;
      case 'VariableDeclaration':for(const d of n.declarations){defaults(d.id,s,level+1);go(d.init);}return;
      case 'FunctionExpression':case 'FunctionDeclaration':case 'ArrowFunctionExpression': {
        if(n.async||n.generator)nope('unreviewed_function_kind');
        const x=child(s,true);if(n.type==='ArrowFunctionExpression')x.names.delete('arguments');
        if(n.id)mark(n.id.name,x);
        for(const p of n.params)pattern(p,x,true);
        for(const p of n.params)defaults(p,x,level+1);
        vars(n.body,x);go(n.body,x);return;
      }
      case 'MemberExpression':
        go(n.object);
        if(n.optional)nope('optional_chain');
        if(!n.computed&&n.property.type==='Identifier')checkName(n.property.name);
        else if(n.computed&&n.property.type==='Literal')literal(n.property);
        else if(n.computed&&n.property.type==='Identifier'&&own(s,n.property.name))go(n.property);
        else nope('dynamic_member');
        return;
      case 'CallExpression':case 'NewExpression':
        if(n.optional)nope('optional_chain');
        if(n.type==='CallExpression'&&n.callee.type==='Identifier'&&n.callee.name==='verifyProperty'){
          if(!propertyHelper||![3,4].includes(n.arguments.length))nope('verify_property_call');
          const [obj,key,desc,opts]=n.arguments;
          if(key.type!=='Literal'||!['string','number'].includes(typeof key.value))nope('verify_property_key');
          function fields(value, allowed, checkValue=false) {
            if(value.type!=='ObjectExpression')nope('verify_property_literal');
            const seen=new Set();
            for(const x of value.properties){
              if(x.type!=='Property'||x.kind!=='init'||x.computed||x.method||x.shorthand)nope('verify_property_shape');
              const name=x.key.type==='Identifier'?x.key.name:x.key.type==='Literal'?x.key.value:null;
              if(!allowed.has(name)||seen.has(name))nope('verify_property_field');
              seen.add(name);
              if(checkValue&&!(x.value.type==='Literal'&&typeof x.value.value==='boolean'))nope('verify_property_option');
            }
          }
          if(!(desc.type==='Identifier'&&desc.name==='undefined'))
            fields(desc,new Set(['value','writable','enumerable','configurable']));
          if(opts)fields(opts,new Set(['restore']),true);
          assertions++;
          arr(n.arguments);return;
        }
        if(n.type==='CallExpression'&&n.callee.type==='Identifier'&&n.callee.name==='assert'){assertions++;arr(n.arguments);return;}
        else if(n.type==='CallExpression'&&n.callee.type==='MemberExpression'&&n.callee.object.type==='Identifier'&&n.callee.object.name==='assert'){
          if(n.callee.computed||!checkedAssert.has(n.callee.property.name))nope('unknown_assertion');
          assertions++;arr(n.arguments);return;
        }
        go(n.callee);arr(n.arguments);return;
      case 'IfStatement':go(n.test);go(n.consequent);go(n.alternate);return;
      case 'ReturnStatement':case 'ThrowStatement':go(n.argument);return;
      case 'ConditionalExpression':go(n.test);go(n.consequent);go(n.alternate);return;
      case 'UnaryExpression':case 'UpdateExpression':go(n.argument);return;
      case 'BinaryExpression':case 'LogicalExpression':go(n.left);go(n.right);return;
      case 'AssignmentExpression':
        if(n.left.type.endsWith('Pattern')){pattern(n.left,s,false);defaults(n.left,s,level+1);}
        else {if(n.left.type==='Identifier'&&!own(s,n.left.name))nope('assignment_to_global');go(n.left);}
        go(n.right);return;
      case 'SequenceExpression':arr(n.expressions);return;
      case 'WhileStatement':case 'DoWhileStatement':go(n.test);go(n.body);return;
      case 'ForStatement':case 'ForOfStatement':case 'ForInStatement': {
        const x=child(s), init=n.init||n.left;if(n.await)nope('await');
        if(init)harvest(init,x);go(init,x);go(n.test,x);go(n.update,x);go(n.right,x);go(n.body,x);return;
      }
      case 'TryStatement':go(n.block);go(n.handler);go(n.finalizer);return;
      case 'CatchClause':{const x=child(s);pattern(n.param,x,true);defaults(n.param,x,level+1);go(n.body,x);return;}
      case 'SwitchStatement':{ go(n.discriminant);const x=child(s);for(const k of n.cases)for(const j of k.consequent)harvest(j,x);arr(n.cases,x);return; }
      case 'SwitchCase':go(n.test);arr(n.consequent);return;
      default:nope(n.type);
    }
  }
  if(root.type!=='Program'||root.sourceType!=='script'||source.includes('__zig_test262_phase_start_v16'))nope('script_shape');
  if(root.body[0]?.directive==='use strict')nope('embedded_strict_directive');
  visit(root,child(null));
  if(!assertions)nope('no_explicit_check');
  return {nodes,assertions};
}
const input=JSON.parse(fs.readFileSync(0,'utf8'));
let out={};
for(const {id,source,propertyHelper} of input){
  try{
    const tree=acorn.parse(source,{ecmaVersion:2025,sourceType:'script'});
    out[id]={admitted:admit(tree,source,propertyHelper===true)};
  }catch(e){if(!(e instanceof Refusal||e instanceof SyntaxError))throw e;out[id]={refused:e instanceof SyntaxError?'invalid_acorn_classic':e.message};}
}
process.stdout.write(JSON.stringify({version:acorn.version,acorn_sha256:pin,node:process.version,rows:out}));
