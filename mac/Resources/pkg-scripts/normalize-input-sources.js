// Decide what the installer may write into the enabled-input-source lists.
//
// System Settings on macOS 26+ stores a third-party input method in
// com.apple.inputsources / AppleEnabledThirdPartyInputSources. A manual
// add does not also put it in com.apple.HIToolbox / AppleEnabledInputSources.
// Text Input Sources shows the parent and the mode once for each list that
// contains them, so writing both lists duplicates KINFX.
//
// Older macOS (this bundle's minimum is 13) still uses the HIToolbox list.
// This file picks one list, keeps exactly one parent plus one Hant mode
// there, and removes KINFX from the other list. Other input sources stay,
// in their original order.
//
// `defaults` and `defaults -currentHost` sometimes read the same plist.
// When the two snapshots match, only the default domain is written. A
// second write would be a second edit of that same plist. When the
// snapshots differ, the host copy is only stripped, unless it is the only
// place KINFX already exists — then that copy is the one we dedupe, and
// the default domain is not given a new copy.
//
// The same logic runs under Node (tests) and osascript -l JavaScript (the
// package postinstall). There is no dependency on python3, which macOS 13+
// does not ship. This file is not in strict mode: osascript's JavaScript
// host provides ObjC and $ as globals.

var THIRD_DOMAIN = 'com.apple.inputsources';
var THIRD_KEY = 'AppleEnabledThirdPartyInputSources';
var HI_DOMAIN = 'com.apple.HIToolbox';
var HI_KEY = 'AppleEnabledInputSources';

function sources() {
  return [
    ['any', THIRD_DOMAIN, THIRD_KEY, 'third'],
    ['any', HI_DOMAIN, HI_KEY, 'hi'],
    ['host', THIRD_DOMAIN, THIRD_KEY, 'third'],
    ['host', HI_DOMAIN, HI_KEY, 'hi'],
  ];
}

function listMeta(listName) {
  if (listName === 'third') return { domain: THIRD_DOMAIN, key: THIRD_KEY };
  if (listName === 'hi') return { domain: HI_DOMAIN, key: HI_KEY };
  throw new Error('bad list ' + listName);
}

function isOurs(entry, bundleId, modeId) {
  if (!entry || typeof entry !== 'object' || Array.isArray(entry)) return false;
  if (entry['Bundle ID'] === bundleId) return true;
  var mode = entry['Input Mode'];
  if (typeof mode !== 'string') return false;
  return mode === modeId || mode === bundleId || mode.indexOf(bundleId + '.') === 0;
}

function parentEntry(bundleId) {
  return {
    'Bundle ID': bundleId,
    InputSourceKind: 'Keyboard Input Method',
  };
}

function modeEntry(bundleId, modeId) {
  return {
    'Bundle ID': bundleId,
    'Input Mode': modeId,
    InputSourceKind: 'Input Mode',
  };
}

function hasOurs(entries, bundleId, modeId) {
  if (!Array.isArray(entries)) return false;
  for (var i = 0; i < entries.length; i++) {
    if (isOurs(entries[i], bundleId, modeId)) return true;
  }
  return false;
}

function normalizeEntries(entries, bundleId, modeId, policy) {
  if (policy === 'strip') {
    var kept = [];
    for (var i = 0; i < entries.length; i++) {
      if (!isOurs(entries[i], bundleId, modeId)) kept.push(entries[i]);
    }
    return kept;
  }
  if (policy !== 'ensure') throw new Error('bad policy ' + policy);
  var out = [];
  var placed = false;
  for (var j = 0; j < entries.length; j++) {
    if (isOurs(entries[j], bundleId, modeId)) {
      if (!placed) {
        out.push(parentEntry(bundleId), modeEntry(bundleId, modeId));
        placed = true;
      }
    } else {
      out.push(entries[j]);
    }
  }
  if (!placed) out.push(parentEntry(bundleId), modeEntry(bundleId, modeId));
  return out;
}

function deepEqual(a, b) {
  if (a === b) return true;
  if (typeof a !== typeof b) return false;
  if (a === null || b === null) return false;
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!deepEqual(a[i], b[i])) return false;
    }
    return true;
  }
  if (typeof a === 'object') {
    var ka = Object.keys(a).sort();
    var kb = Object.keys(b).sort();
    if (ka.length !== kb.length) return false;
    for (var j = 0; j < ka.length; j++) {
      if (ka[j] !== kb[j] || !deepEqual(a[ka[j]], b[kb[j]])) return false;
    }
    return true;
  }
  return false;
}

function scopeOf(scope) {
  scope = scope || {};
  return {
    third: scope.third === undefined ? null : scope.third,
    hi: scope.hi === undefined ? null : scope.hi,
  };
}

function parseMajor(osMajor) {
  if (typeof osMajor === 'boolean' || osMajor === null || osMajor === '') {
    throw new Error('bad os major: ' + osMajor);
  }
  var major = Number(osMajor);
  if (!isFinite(major)) throw new Error('bad os major: ' + osMajor);
  return major;
}

function decide(entries, policy, bundleId, modeId) {
  var base = Array.isArray(entries) ? entries : [];
  var next = normalizeEntries(base, bundleId, modeId, policy);
  if (Array.isArray(entries) && deepEqual(entries, next)) return { action: 'leave' };
  return { action: 'write', entries: next };
}

// lists.any / lists.host: { third: array|null, hi: array|null }.
// null means that key (or the whole domain) is absent.
// Returns write operations in apply order. `leave` results are omitted.
function plan(osMajor, lists, bundleId, modeId) {
  var modern = parseMajor(osMajor) >= 26;
  var enableName = modern ? 'third' : 'hi';
  var otherName = modern ? 'hi' : 'third';
  var any = scopeOf(lists.any);
  var hostIn = scopeOf(lists.host);
  var hostDistinct = !(deepEqual(any.third, hostIn.third) && deepEqual(any.hi, hostIn.hi));
  var host = hostDistinct ? hostIn : { third: null, hi: null };
  var scopes = { any: any, host: host };
  var enableAnyHas = hasOurs(any[enableName], bundleId, modeId);
  var enableHostHas = hasOurs(host[enableName], bundleId, modeId);
  var primary = !enableAnyHas && enableHostHas ? 'host' : 'any';
  var secondary = primary === 'any' ? 'host' : 'any';
  var writes = [];

  function consider(scope, listName, policy) {
    var current = scopes[scope][listName];
    if (policy === 'strip' && !hasOurs(current, bundleId, modeId)) return;
    var decision = decide(current, policy, bundleId, modeId);
    if (decision.action !== 'write') return;
    writes.push({ scope: scope, list: listName, entries: decision.entries });
  }

  consider(primary, enableName, 'ensure');
  consider(secondary, enableName, 'strip');
  consider('any', otherName, 'strip');
  consider('host', otherName, 'strip');
  return writes;
}

function xmlEscape(text) {
  return String(text)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/\r/g, '&#13;')
    .replace(/\n/g, '&#10;');
}

function xmlValue(value) {
  if (typeof value === 'string') return '<string>' + xmlEscape(value) + '</string>';
  if (typeof value === 'boolean') return value ? '<true/>' : '<false/>';
  if (typeof value === 'number') {
    if (!isFinite(value)) throw new Error('bad number');
    if (Math.floor(value) === value) return '<integer>' + String(value) + '</integer>';
    return '<real>' + String(value) + '</real>';
  }
  if (Array.isArray(value)) {
    var inner = '';
    for (var i = 0; i < value.length; i++) inner += xmlValue(value[i]);
    return '<array>' + inner + '</array>';
  }
  if (value && typeof value === 'object') return '<dict>' + dictInner(value) + '</dict>';
  throw new Error('unsupported plist value');
}

function dictInner(obj) {
  var keys = Object.keys(obj);
  var out = '';
  for (var i = 0; i < keys.length; i++) {
    out += '<key>' + xmlEscape(keys[i]) + '</key>' + xmlValue(obj[keys[i]]);
  }
  return out;
}

function entryXml(entry) {
  if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
    throw new Error('input source entry is not a dictionary');
  }
  return '<dict>' + dictInner(entry) + '</dict>';
}

function importFoundation() {
  if (typeof ObjC !== 'undefined') ObjC.import('Foundation');
}

function exists(path) {
  if (typeof ObjC !== 'undefined') {
    importFoundation();
    return $.NSFileManager.defaultManager.fileExistsAtPath(path) ? true : false;
  }
  return require('fs').existsSync(path);
}

function readFile(path) {
  if (typeof ObjC !== 'undefined') {
    importFoundation();
    var text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
    if (!text) throw new Error('read failed ' + path);
    return ObjC.unwrap(text);
  }
  return require('fs').readFileSync(path, 'utf8');
}

function writeFile(path, text) {
  if (typeof ObjC !== 'undefined') {
    importFoundation();
    var ok = $(text).writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null);
    if (!ok) throw new Error('write failed ' + path);
    return;
  }
  require('fs').writeFileSync(path, text);
}

function loadArray(dir, scope, slot) {
  var path = dir + '/' + scope + '-' + slot + '.json';
  if (!exists(path)) return null;
  return JSON.parse(readFile(path));
}

function sourcesTsv() {
  var rows = sources();
  var lines = [];
  for (var i = 0; i < rows.length; i++) lines.push(rows[i].join('\t'));
  return lines.join('\n') + '\n';
}

function normalizeDir(osMajor, bundleId, modeId, inDir, planDir) {
  var lists = {
    any: { third: loadArray(inDir, 'any', 'third'), hi: loadArray(inDir, 'any', 'hi') },
    host: { third: loadArray(inDir, 'host', 'third'), hi: loadArray(inDir, 'host', 'hi') },
  };
  var writes = plan(osMajor, lists, bundleId, modeId);
  var manifest = [];
  for (var i = 0; i < writes.length; i++) {
    var meta = listMeta(writes[i].list);
    var linesPath = planDir + '/' + String(i) + '.lines';
    var lines = [];
    for (var j = 0; j < writes[i].entries.length; j++) lines.push(entryXml(writes[i].entries[j]));
    writeFile(linesPath, lines.length ? lines.join('\n') + '\n' : '');
    manifest.push([writes[i].scope, meta.domain, meta.key, linesPath].join('\t'));
  }
  writeFile(planDir + '/manifest.tsv', manifest.length ? manifest.join('\n') + '\n' : '');
}

function cli(argv) {
  var cmd = argv[0];
  if (cmd === 'sources-file') {
    writeFile(argv[1], sourcesTsv());
    return 'ok';
  }
  if (cmd === 'normalize-dir') {
    normalizeDir(argv[1], argv[2], argv[3], argv[4], argv[5]);
    return 'ok';
  }
  throw new Error('unknown command ' + cmd);
}

function run(argv) {
  return cli(argv);
}

if (typeof module !== 'undefined' && module.exports) {
  module.exports = {
    sources: sources,
    isOurs: isOurs,
    parentEntry: parentEntry,
    modeEntry: modeEntry,
    normalizeEntries: normalizeEntries,
    plan: plan,
    entryXml: entryXml,
    deepEqual: deepEqual,
  };
}

if (typeof process !== 'undefined' && process.versions && process.versions.node && require.main === module) {
  try {
    var out = cli(process.argv.slice(2));
    if (out) process.stdout.write(out + '\n');
  } catch (error) {
    console.error(error && error.stack ? error.stack : error);
    process.exit(1);
  }
}
