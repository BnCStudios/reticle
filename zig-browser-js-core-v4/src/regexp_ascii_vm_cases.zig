//! Authored local ordinary standalone VM witnesses. No host or archive.
pub const ordinary = [_][]const u8{
    "let m=/((1)|(12))((3)|(23))/.exec('123'); m.length===7 && m[0]==='123' && m[1]==='1' && m[2]==='1' && m[3]===undefined && Object.hasOwn(m,'3') && m[4]==='23' && m[5]===undefined && m[6]==='23' && m.index===0 && m.input==='123' && m.groups===undefined;",
    "let first=/a|ab/.exec('zab'); let second=/ab|a/.exec('zab'); Array.isArray(first) && first[0]==='a' && second[0]==='ab' && first.index===1 && second.index===1;",
    "let count=0; let r=/cat/; r.exec=function(s){count+=1; return s==='42'?{}:null;}; let hit=r.test(42); let miss=r.test(1); hit && !miss && count===2;",
    "let count=0; let re=/day/; let obj={exec:function(s){count+=1; return s==='paper'?{}:null;}}; let f=re.test; f.call(obj,'paper') && !f.call(obj,'stone') && count===2;",
    "let n=0; let r=/(ab|a)/i; let marker={valueOf:function(){n+=1;return 999;}}; r.lastIndex=marker; let out=r.exec('zAB'); let no=r.test('none'); out[0]==='AB' && out.index===1 && !no && r.lastIndex===marker && n===2;",
    "let r=/ab/; r.exec=7; r.test('aab') && !r.test('letters');",
    "let a=RegExp('ab','i');let b=new RegExp('cd'); a instanceof RegExp && a.source==='ab' && a.flags==='i' && a.ignoreCase && a.test('AB') && b.exec('xcd')[0]==='cd';",
    "let r=/word/; let seen=0; let needle={toString:function(){r.exec=function(){seen+=1;return {};};return 'other';}};r.test(needle) && seen===1;",
    "let a=24/3; a/=2; let b=(/word/); a===4 && b.test('word');",
    "let a=/word/;let b=/word/; a!==b && a.lastIndex===0 && b.lastIndex===0;",
};
