import assert from 'node:assert/strict';
import { compileEts } from './ets-loader.mjs';

/** Execute production controller methods in Node; native rendering still needs device checks. */
export function compileArkUIController(source, name) {
  assert.match(name, /^[A-Za-z_$][\w$]*$/);
  // Class-level UI members close at two-space indentation. Preserve methods between builders.
  const logic = source
    .replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm, '')
    .replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm, '')
    .replace(/@(StorageProp|StorageLink|Watch)\([^\r\n)]*\)[ \t]*/g, '')
    .replace(/@(Entry|Component|State|Prop|Link|ObjectLink|BuilderParam)\b[ \t]*/g, '')
    .replace(new RegExp('^(?:export )?struct ' + name + '\\s*\\{', 'm'), 'export class ' + name + ' {');
  assert.ok(logic.includes('export class ' + name), 'Missing component: ' + name);
  assert.equal(/^\s*@\w+/m.test(logic), false, 'New ArkUI decorators need an explicit controller extraction update');
  return compileEts(logic, name + '.logic.ts');
}
