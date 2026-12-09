import { readFileSync, readdirSync } from 'node:fs';

const targets = new Map([
  ['cascade.zig', 'test-cascade'],
  ['conditional_value.zig', 'test-cascade'],
  ['named_colors.zig', 'test-cascade'],
  ['rgb.zig', 'test-cascade'],
  ['variables.zig', 'test-cascade'],
  ['freestanding.zig', 'audit-boundaries'],
]);
for (const file of readdirSync('src').filter(name => name.endsWith('.zig')).sort()) {
  const source = readFileSync(`src/${file}`, 'utf8');
  const lines = source.trimEnd().split('\n').length;
  const tests = source.match(/^test /gm)?.length ?? 0;
  console.log(`src/${file} -> ${targets.get(file) ?? 'unmapped'} | ${lines} lines | ${tests} tests`);
}
