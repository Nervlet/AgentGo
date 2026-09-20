import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const pages = [
  ['terminal/components/TerminalAppearancePage.ets', ['preferencesControls', 'livePreview']],
  ['settings/components/AgentAccountsPage.ets', ['authenticationFields']],
  ['settings/components/CredentialsPage.ets', ['details', 'editor']],
  ['settings/components/HostEditor.ets', ['connectionFields', 'authenticationFields']]
];

for (const [file, builders] of pages) {
  test(file + ' section callbacks retain the owning page during rendering and updates', () => {
    const source = readFileSync(new URL('../../entry/src/main/ets/features/' + file, import.meta.url), 'utf8');
    const callbacks = [...source.matchAll(/SettingsSection\(\{[^\n]*?body: (.+) \}\)/g)].map(match => match[1]);
    assert.equal(callbacks.length, builders.length);
    callbacks.forEach((expression, index) => {
      const observed = [];
      const page = { value: 'initial', render() { observed.push(this.value); } };
      page[builders[index]] = function () { this.render(); };
      // BuilderParam invokes its callback as a member of the child component.
      // Passing a bare page method changes its receiver and reproduces the crash.
      const section = { body: new Function('return (' + expression + ');').call(page) };
      section.body();
      page.value = 'updated';
      section.body();
      assert.deepEqual(observed, ['initial', 'updated']);
    });
  });
}
