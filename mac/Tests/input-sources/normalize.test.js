const assert = require('node:assert/strict');
const test = require('node:test');
const path = require('node:path');

const mod = require(path.join(__dirname, '../../Resources/pkg-scripts/normalize-input-sources.js'));

const ID = 'hk.kinfx.inputmethod.KINFXInput';
const MODE = ID + '.Hant';

function parent() {
  return mod.parentEntry(ID);
}
function mode() {
  return mod.modeEntry(ID, MODE);
}
function us(name) {
  return {
    InputSourceKind: 'Keyboard Layout',
    'KeyboardLayout ID': 0,
    'KeyboardLayout Name': name || 'U.S.',
  };
}
function lists(anyThird, anyHi, hostThird, hostHi) {
  return {
    any: { third: anyThird, hi: anyHi },
    host: { third: hostThird, hi: hostHi },
  };
}
function applyWrites(input, writes) {
  const next = JSON.parse(JSON.stringify(input));
  for (const write of writes) next[write.scope][write.list] = write.entries;
  return next;
}
function kinds(entries) {
  return (entries || []).filter((entry) => mod.isOurs(entry, ID, MODE)).map((entry) => entry.InputSourceKind);
}

test('sources cover both domains and both defaults scopes', () => {
  assert.deepEqual(mod.sources(), [
    ['any', 'com.apple.inputsources', 'AppleEnabledThirdPartyInputSources', 'third'],
    ['any', 'com.apple.HIToolbox', 'AppleEnabledInputSources', 'hi'],
    ['host', 'com.apple.inputsources', 'AppleEnabledThirdPartyInputSources', 'third'],
    ['host', 'com.apple.HIToolbox', 'AppleEnabledInputSources', 'hi'],
  ]);
});

test('a near-miss bundle id is not KINFX', () => {
  const other = { 'Bundle ID': ID + 'Extra', InputSourceKind: 'Keyboard Input Method' };
  assert.equal(mod.isOurs(other, ID, MODE), false);
  assert.equal(mod.isOurs({ 'Bundle ID': 'com.apple.keylayout.US' }, ID, MODE), false);
  assert.equal(mod.isOurs({ 'Input Mode': MODE }, ID, MODE), true);
});

test('macOS 26 fresh install writes the third-party list only', () => {
  const input = lists(null, null, null, null);
  const writes = mod.plan(26, input, ID, MODE);
  assert.deepEqual(writes, [
    { scope: 'any', list: 'third', entries: [parent(), mode()] },
  ]);
  const again = mod.plan(26, applyWrites(input, writes), ID, MODE);
  assert.deepEqual(again, []);
});

test('macOS 13 fresh install writes the HIToolbox list only', () => {
  const writes = mod.plan(13, lists(null, null, null, null), ID, MODE);
  assert.deepEqual(writes, [
    { scope: 'any', list: 'hi', entries: [parent(), mode()] },
  ]);
});

test('reinstall on a healthy macOS 26 machine does not touch HIToolbox', () => {
  const input = lists([parent(), mode()], [us()], null, null);
  assert.deepEqual(mod.plan(26, input, ID, MODE), []);
  assert.deepEqual(mod.plan('26', input, ID, MODE), []);
});

test('macOS 26 collapses the M5 duplicate and strips HIToolbox', () => {
  const japanese = { InputSourceKind: 'Keyboard Layout', 'KeyboardLayout ID': 1, 'KeyboardLayout Name': '日本語' };
  const other = { 'Bundle ID': ID + 'Extra', InputSourceKind: 'Keyboard Input Method' };
  const input = lists(
    [us(), parent(), other, parent(), mode(), japanese],
    [us('A & B < C'), parent(), mode()],
    null,
    null,
  );
  const writes = mod.plan(26, input, ID, MODE);
  const third = writes.find((write) => write.list === 'third');
  const hi = writes.find((write) => write.list === 'hi');
  assert.deepEqual(third.entries, [us(), parent(), mode(), other, japanese]);
  assert.deepEqual(hi.entries, [us('A & B < C')]);
  assert.deepEqual(kinds(third.entries), ['Keyboard Input Method', 'Input Mode']);
  assert.deepEqual(kinds(hi.entries), []);
  const next = applyWrites(input, writes);
  assert.deepEqual(mod.plan(26, next, ID, MODE), []);
});

test('upgrade that only enabled HIToolbox moves KINFX to the third-party list', () => {
  const input = lists(null, [us(), parent(), mode()], null, null);
  const writes = mod.plan(26, input, ID, MODE);
  assert.deepEqual(writes.map((write) => [write.scope, write.list]), [
    ['any', 'third'],
    ['any', 'hi'],
  ]);
  assert.deepEqual(writes[0].entries, [parent(), mode()]);
  assert.deepEqual(writes[1].entries, [us()]);
});

test('macOS 13 with both lists keeps one HIToolbox copy and strips the third-party list', () => {
  const input = lists(
    [parent(), parent(), mode()],
    [us(), parent(), mode(), parent()],
    null,
    null,
  );
  const writes = mod.plan(15, input, ID, MODE);
  const hi = writes.find((write) => write.list === 'hi');
  const third = writes.find((write) => write.list === 'third');
  assert.deepEqual(hi.entries, [us(), parent(), mode()]);
  assert.deepEqual(third.entries, []);
});

test('an identical host snapshot is left for the next run, then stripped', () => {
  const dirtyThird = [parent(), parent(), mode()];
  const dirtyHi = [us(), parent(), mode()];
  const input = lists(dirtyThird, dirtyHi, dirtyThird, dirtyHi);
  const writes = mod.plan(26, input, ID, MODE);
  assert.ok(writes.every((write) => write.scope === 'any'));
  const shadow = applyWrites(input, writes);
  const second = mod.plan(26, shadow, ID, MODE);
  const cleaned = applyWrites(shadow, second);
  assert.deepEqual(kinds(cleaned.any.third), ['Keyboard Input Method', 'Input Mode']);
  assert.deepEqual(kinds(cleaned.host.third), []);
  assert.deepEqual(kinds(cleaned.host.hi), []);
  assert.deepEqual(mod.plan(26, cleaned, ID, MODE), []);
});

test('a distinct host-only copy is deduped in place and not copied into the default domain', () => {
  const input = lists(null, [us()], [parent(), parent(), mode()], [us()]);
  const writes = mod.plan(26, input, ID, MODE);
  assert.deepEqual(writes.map((write) => write.scope + ':' + write.list), ['host:third']);
  assert.deepEqual(writes[0].entries, [parent(), mode()]);
});

test('a distinct dirty host copy is stripped while the default domain is kept', () => {
  const input = lists(
    [us(), parent(), mode()],
    [us(), parent()],
    [parent(), mode(), mode()],
    [parent(), us()],
  );
  const writes = mod.plan(26, input, ID, MODE);
  const next = applyWrites(input, writes);
  assert.deepEqual(kinds(next.any.third), ['Keyboard Input Method', 'Input Mode']);
  assert.deepEqual(kinds(next.any.hi), []);
  assert.deepEqual(next.any.hi, [us()]);
  assert.deepEqual(kinds(next.host.third), []);
  assert.deepEqual(next.host.hi, [us()]);
});

test('entry xml escapes strings and keeps integers and booleans', () => {
  const xml = mod.entryXml({
    InputSourceKind: 'Keyboard Layout',
    'KeyboardLayout ID': 252,
    'KeyboardLayout Name': 'A & B < C "D"\nline',
    AppleEnabled: true,
  });
  assert.equal(
    xml,
    '<dict><key>InputSourceKind</key><string>Keyboard Layout</string>' +
      '<key>KeyboardLayout ID</key><integer>252</integer>' +
      '<key>KeyboardLayout Name</key><string>A &amp; B &lt; C &quot;D&quot;&#10;line</string>' +
      '<key>AppleEnabled</key><true/></dict>',
  );
  const pair = mod.entryXml(parent());
  assert.match(pair, new RegExp('<key>Bundle ID</key><string>' + ID + '</string>'));
  assert.match(pair, /<string>Keyboard Input Method<\/string>/);
  assert.doesNotMatch(pair, /Input Mode/);
});

test('a bad OS version is rejected', () => {
  assert.throws(() => mod.plan('', lists(null, null, null, null), ID, MODE));
  assert.throws(() => mod.plan('nope', lists(null, null, null, null), ID, MODE));
});
