// Build a pinned, offline Phoenix range profile from a local public-source checkout.
// Usage: node swaggro/tools/build_ranges.js <Phoenix checkout> [output.lua]
// Imports YAML inheritance, SQL pool modifiers and literal lifecycle setters.
// Requires Python + PyYAML for the public source's YAML data (build time only).
// No Lua scripts are executed and no database/server connection is made.
const fs = require('fs');
const path = require('path');
const cp = require('child_process');

function sqlValues(text) {
  const result = [];
  let field = '', quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted && c === '\\' && i + 1 < text.length) { field += text[++i]; continue; }
    if (c === "'") {
      if (quoted && text[i + 1] === "'") { field += "'"; i++; }
      else quoted = !quoted;
    } else if (c === ',' && !quoted) { result.push(field.trim()); field = ''; }
    else field += c;
  }
  if (quoted) throw new Error('Unterminated SQL string');
  result.push(field.trim());
  return result;
}

function readRows(root, table) {
  const filename = 'sql/' + table + '.sql';
  return fs.readFileSync(path.join(root, filename), 'utf8').split(/\r?\n/).flatMap((line, i) => {
    const match = line.match(new RegExp('^INSERT INTO `' + table + '` VALUES \\((.*)\\);'));
    return match ? [{ values: sqlValues(match[1]), source: filename + ':' + (i + 1) }] : [];
  });
}

function scriptRanges(source, filename) {
  const fields = {}, uncertain = [];
  const text = source.replace(/--\[\[[\s\S]*?\]\]/g, '').replace(/--[^\n]*/g, '');
  for (const [token, key] of [['SIGHT_RANGE', 'sight'], ['SOUND_RANGE', 'sound'], ['MAGIC_RANGE', 'magic']]) {
    const mentions = [...text.matchAll(new RegExp('(?:set|add|del)MobMod\\(xi\\.mobMod\\.' + token + '\\b', 'g'))];
    if (!mentions.length) continue;
    const accepted = [];
    for (const fn of text.matchAll(/^entity\.(onMobInitialize|onMobSpawn)\s*=\s*function\(mob\)\s*\n([\s\S]*?)^end\b/gm)) {
      const body = fn[2];
      for (const setter of body.matchAll(new RegExp('^    mob:setMobMod\\(xi\\.mobMod\\.' + token + ',\\s*(\\d+)\\s*\\)\\s*$', 'gm'))) {
        // A direct four-space setter is accepted only in an unambiguous body.
        // Reject bodies containing control flow/nested functions rather than
        // guessing whether an override is conditional or changes during battle.
        if (/\b(if|for|while|repeat|function)\b/.test(body)) continue;
        const value = Number(setter[1]);
        if (value > 0 && value <= 100) accepted.push(value);
      }
    }
    if (accepted.length === mentions.length && new Set(accepted).size === 1) fields[key] = accepted[0];
    else uncertain.push(key);
  }
  return { ...fields, uncertain, source: filename };
}

function build(root) {
  const revision = cp.execFileSync('git', ['-C', root, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();
  const header = fs.readFileSync(path.join(root, 'src/map/entities/mob_entity.h'), 'utf8');
  const sight = Number(header.match(/sight_range\{\s*(\d+)\.f\s*\}/)?.[1]);
  const sound = Number(header.match(/sound_range\{\s*(\d+)\.f\s*\}/)?.[1]);
  const magic = Number(header.match(/magic_range\{\s*(\d+)\.f\s*\}/)?.[1]);
  const controller = fs.readFileSync(path.join(root, 'src/map/ai/controllers/mob_controller.cpp'), 'utf8');
  if (!sight || !sound || !magic || !controller.includes('facing(PMob->loc.p, PTarget->loc.p, 64)') ||
      !controller.includes('currentDistance < PMob->getMobMod(xi::MobMod::MagicRange)') ||
      !controller.includes('GetSpell()->hasMPCost()')) throw new Error('Review changed detection defaults/cone/magic logic before regenerating.');
  const zones = new Map(readRows(root, 'zone_settings').map(r => [Number(r.values[0]), r.values[3]]));
  const groups = new Map(readRows(root, 'mob_groups').map(r => [r.values[2] + ':' + r.values[0], Number(r.values[1])]));
  const pools = new Map();
  for (const row of readRows(root, 'mob_pool_mods')) {
    const [id, mod, value, isMob] = row.values.map(Number);
    if (isMob !== 1 || ![4, 5, 72].includes(mod)) continue;
    if (!(value > 0 && value <= 100)) throw new Error('Review range modifier: ' + row.source);
    const record = pools.get(id) || {};
    record[{4:'sight', 5:'sound', 72:'magic'}[mod]] = value;
    record.source = row.source;
    pools.set(id, record);
  }
  const yaml = JSON.parse(cp.execFileSync('python', [path.join(__dirname, 'read_yaml_ranges.py'), root],
    { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 }));
  const poolSpecies = new Map(readRows(root, 'mob_pools').map(r => [Number(r.values[0]), r.values[3]]));
  const spawns = new Map();
  for (const row of readRows(root, 'mob_spawn_points')) {
    const [id, , mobname, display, group] = row.values;
    const sid = Number(id), zone = (sid >>> 12) & 0xFFF;
    const pool = groups.get(zone + ':' + group);
    const inherited = yaml.species[poolSpecies.get(pool)] || {};
    spawns.set(sid, { id: sid, name: display, script: mobname, ...inherited,
      inherited: Object.keys(inherited).length > 0, ...pools.get(pool) });
  }
  for (const spawn of yaml.spawns) spawns.set(spawn.id, spawn);
  const scripts = new Map(), records = new Map(), audit = [];
  for (const spawn of spawns.values()) {
    const sid = spawn.id, zone = (sid >>> 12) & 0xFFF;
    if (!zones.has(zone)) throw new Error('Missing zone name for ' + sid);
    const filename = 'scripts/zones/' + zones.get(zone) + '/mobs/' + spawn.script + '.lua';
    if (!scripts.has(filename)) {
      const absolute = path.join(root, filename);
      const data = fs.existsSync(absolute) ? scriptRanges(fs.readFileSync(absolute, 'utf8'), filename) : { uncertain: [] };
      scripts.set(filename, data);
      if (data.uncertain.length) audit.push({ file: filename, fields: data.uncertain });
    }
    const script = scripts.get(filename);
    const record = { name: spawn.name, zone, sight: script.sight ?? spawn.sight, sound: script.sound ?? spawn.sound,
      magic: script.magic ?? spawn.magic,
      source: [spawn.source, spawn.inherited ? 'data/ecosystems.yaml' : null,
        script.sight || script.sound || script.magic || script.uncertain.length ? script.source : null].filter(Boolean).join('; '),
      uncertain: script.uncertain.join(', ') };
    // A dynamic script may supersede a pool modifier. Do not label it static.
    for (const field of script.uncertain) delete record[field];
    if (record.sight || record.sound || record.magic || record.uncertain) records.set(sid, record);
  }
  return { revision, sight, sound, magic, records, audit };
}

function luaString(value) { return JSON.stringify(value); }
function write(profile, output) {
  const lines = [
    '-- Generated by tools/build_ranges.js; numeric facts from Phoenix public source.',
    '-- Public source is not proof of deployed-server values. Shared/dynamic scripts may override defaults.',
    'return {', '    revision = ' + luaString(profile.revision) + ',',
    '    repository = "https://github.com/phoenixffxi/Phoenix",',
    `    defaults = { sight = ${profile.sight}, sound = ${profile.sound}, magic = ${profile.magic}, angle = 90 },`,
    '    monsters = {',
  ];
  for (const [id, r] of [...profile.records].sort((a, b) => a[0] - b[0])) {
    const fields = [`name = ${luaString(r.name)}`, `zone = ${r.zone}`];
    for (const key of ['sight', 'sound', 'magic']) if (r[key] != null) fields.push(key + ' = ' + r[key]);
    if (r.source) fields.push('source = ' + luaString(r.source));
    if (r.uncertain) fields.push('uncertain = ' + luaString(r.uncertain));
    lines.push(`        [${id}] = { ${fields.join(', ')} },`);
  }
  lines.push('    },', '}');
  fs.writeFileSync(output, lines.join('\n') + '\n');
  fs.writeFileSync(output.replace(/\.lua$/, '_audit.json'), JSON.stringify({ revision: profile.revision,
    policy: 'YAML ecosystem/family/species/template/spawn inheritance, legacy SQL pool ranges, and unconditional literal lifecycle setters. Unresolved script ranges use labeled defaults. Shared scripts and runtime changes are not exhaustively resolved.',
    unresolved: profile.audit }, null, 2) + '\n');
}

if (require.main === module) {
  const root = process.argv[2];
  if (!root) throw new Error('Usage: node build_ranges.js <Phoenix checkout> [output.lua]');
  const output = process.argv[3] || path.join(__dirname, '..', 'swaggro_phoenix.lua');
  const result = build(root);
  write(result, output);
  console.log(`Phoenix ${result.revision}: ${result.records.size} override/caution records; ${result.audit.length} unresolved scripts; defaults ${result.sight}/${result.sound}/${result.magic}.`);
}
module.exports = { sqlValues, scriptRanges, build };
