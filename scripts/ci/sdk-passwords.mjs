import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createRequire } from 'node:module';

const builtin = createRequire(import.meta.url);
// CLT 6.1 ships the decoder inside hvigor-ohos-plugin, but importing the entire
// plugin outside Hvigor fails because @ohos/hvigor is injected only at build time.
// Execute the *installed SDK's* decoder with a quiet error adapter instead. This
// is not a sandbox for untrusted code: the SDK archive must already be verified.
export function loadPasswordDecoder(file) {
  const module = { exports: {} };
  const quietLogger = { printErrorExit() { throw Error('Invalid Hvigor password or companion material'); } };
  const context = { exports: module.exports, module, __dirname: path.dirname(file),
    require(name) {
      if (['buffer', 'crypto', 'fs', 'path'].includes(name)) return builtin(name);
      if (name === './log/ohos-logger.js') return { OhosLogger: { getLogger: () => quietLogger } };
      throw Error('Unsupported SDK password-decoder dependency');
    } };
  new vm.Script(fs.readFileSync(file, 'utf8'), { filename: file }).runInNewContext(context, { timeout: 1000 });
  const decoder = module.exports.DecipherUtil;
  if (typeof decoder?.decryptPwd !== 'function') throw Error('SDK password decoder API changed');
  return (directory, ciphertext, field) => {
    try {
      const password = decoder.decryptPwd(directory, ciphertext, field);
      if (typeof password !== 'string' || !password) throw Error('Empty signing password');
      return password;
    } catch { throw Error('Cannot decrypt signing password; export encrypted passwords with their original material directory'); }
  };
}
