"""Build offline detection facts from Phoenix. Never execute upstream Lua/SQL.

Usage: python build_detection.py CHECKOUT [--output FILE]
Python + PyYAML are build-time dependencies only. Module YAML uses RFC7396.
Runtime scripts with conditional/shared setters remain explicitly marked estimates.
"""
import argparse
import collections
import copy
import hashlib
import json
import pathlib
import re
import subprocess
import yaml

FLAGS = {'sight': 1, 'hearing': 2, 'lowhp': 4, 'magic': 32, 'ability': 64, 'scent': 256}
FIELDS = {'Aggro': 1, 'Sight': 2, 'Sound': 4, 'Blood': 8, 'Magic': 16, 'JA': 32,
          'TrueSight': 64, 'TrueSound': 128, 'Scent': 256, 'Link': 512}
LINK_MODS = {'sublink': 10, 'link_radius': 11, 'superlink': 26, 'no_link': 69, 'one_way_linking': 74}
LINK_TOKEN = re.compile(r'\bxi\.mobMod\.(?:SUBLINK|LINK_RADIUS|SUPERLINK|NO_LINK|ONE_WAY_LINKING)\b|:setLink\(')
LOADER = getattr(yaml, 'CSafeLoader', yaml.SafeLoader)


def merge_patch(target, patch):
    if not isinstance(patch, dict):
        return copy.deepcopy(patch)
    result = copy.deepcopy(target) if isinstance(target, dict) else {}
    for key, value in patch.items():
        if value is None:
            result.pop(key, None)
        else:
            result[key] = merge_patch(result.get(key), value)
    return result


def sql_values(text):
    values, part, quoted, i = [], '', False, 0
    while i < len(text):
        char = text[i]
        if quoted and char == '\\' and i + 1 < len(text):
            i += 1
            part += text[i]
        elif char == "'":
            if quoted and i + 1 < len(text) and text[i + 1] == "'":
                part += "'"
                i += 1
            else:
                quoted = not quoted
        elif char == ',' and not quoted:
            values.append(part.strip())
            part = ''
        else:
            part += char
        i += 1
    if quoted:
        raise ValueError('Unterminated SQL literal')
    return values + [part.strip()]


def sql_rows(root, table):
    for line in (root / ('sql/' + table + '.sql')).read_text(encoding='utf-8').splitlines():
        match = re.match(r'INSERT INTO `' + table + r'` VALUES \((.*)\);', line)
        if match:
            yield sql_values(match[1])


def layer(state, node):
    """Attribute inheritance: an explicit detects list REPLACES its parent."""
    state = copy.deepcopy(state)
    attrs = (node or {}).get('attributes') or {}
    if 'detects' in attrs:
        values = attrs['detects']
        if not isinstance(values, list) or any(v not in FLAGS and v != 'none' for v in values):
            raise ValueError('Unknown detection list: ' + repr(values))
        state['detects'] = 0
        for value in values:
            state['detects'] |= FLAGS.get(value, 0)
    for key in ('aggressive', 'true_detection', 'links'):
        if key in (attrs.get('behaviors') or {}):
            value = attrs['behaviors'][key]
            if type(value) is not bool:
                raise ValueError('Non-boolean behavior: ' + key)
            state[key] = value
    state.setdefault('mob_mods', {}).update(attrs.get('mob_mods') or {})
    return state


def mask(state):
    flags = state['detects']
    result = int(state['aggressive']) | (int(state['links']) << 9)
    for key, source in [('Sight', 'sight'), ('Sound', 'hearing'), ('Blood', 'lowhp'),
                        ('Magic', 'magic'), ('JA', 'ability'), ('Scent', 'scent')]:
        if flags & FLAGS[source]:
            result |= FIELDS[key]
    # True detection is not an additional sense. Hearing-only monsters never
    # acquire a sight cone simply because the server bypasses Sneak/Invisible.
    if state['true_detection']:
        if result & FIELDS['Sight']:
            result |= FIELDS['TrueSight']
        if result & FIELDS['Sound']:
            result |= FIELDS['TrueSound']
    return result


def without_comments(text):
    text = re.sub(r'--\[(=*)\[.*?\]\1\]', '', text, flags=re.S)
    return re.sub(r'--[^\n]*', '', text)


def detection_expression(expr):
    expr = expr.strip()
    if re.fullmatch(r'0x[\da-fA-F]+|\d+', expr):
        return int(expr, 16 if expr.startswith('0x') else 10)
    if expr.startswith('bit.bor(') and expr.endswith(')'):
        args = expr[8:-1].split(',')
    else:
        args = [expr]
    value = 0
    for arg in args:
        token = re.fullmatch(r'xi\.detects\.([A-Z]+)', arg.strip())
        if not token or token[1].lower() not in {*FLAGS, 'none'}:
            return None
        value |= FLAGS.get(token[1].lower(), 0)
    return value


PATTERNS = {
    'detects': r'(?:set|add|del)MobMod\(\s*xi\.mobMod\.DETECTION\b',
    'aggressive': r'setAggressive\(', 'true_detection': r'setTrueDetection\(',
}


def script_facts(text, pool=None, pool_keys=None):
    """Accept literal, unconditional lifecycle setters, never arbitrary code."""
    text = without_comments(text)
    # A pool comparison is a static identity check, not changing game state.
    # Only this exact single-level form is folded; every other branch stays a
    # caution. This distinguishes wall Groundskeepers from roaming ones.
    if pool is not None and pool_keys:
        def pool_branch(match):
            expected=pool_keys.get(match[1])
            if expected is None or re.search(r'\b(if|else|for|while|repeat|function|return)\b', match[2]):
                return match[0]
            if pool != expected:
                return ''
            return re.sub(r'^    ', '', match[2], flags=re.M)
        text=re.sub(r'^    if mob:getPool\(\) == xi\.mobPool\.([A-Z0-9_]+) then\s*\n(.*?)^    end\s*$',
                    pool_branch, text, flags=re.M | re.S)
    setters, uncertain = {}, set()
    for field, pattern in PATTERNS.items():
        total = len(re.findall(pattern, text))
        if not total:
            if field == 'detects' and 'xi.mobMod.DETECTION' in text:
                uncertain.add(field)
            continue
        accepted = []
        for event in ('onMobInitialize', 'onMobSpawn'):
            match = re.search(r'^entity\.' + event + r'\s*=\s*function\(mob\)\s*\n(.*?)^end\b', text, re.M | re.S)
            if not match or re.search(r'\b(if|for|while|repeat|function|return)\b', match[1]):
                continue
            if field == 'detects':
                expression = r'^    mob:setMobMod\(\s*xi\.mobMod\.DETECTION\s*,\s*(.*?)\)\s*$'
            else:
                method = 'setAggressive' if field == 'aggressive' else 'setTrueDetection'
                expression = r'^    mob:' + method + r'\(\s*(true|false)\s*\)\s*$'
            for call in re.finditer(expression, match[1], re.M):
                value = detection_expression(call[1]) if field == 'detects' else call[1] == 'true'
                if value is not None:
                    accepted.append(value)
        if len(accepted) == total:
            setters[field] = accepted[-1]
        else:
            uncertain.add(field)
    return setters, sorted(uncertain)


def link_script_facts(text):
    """Only fold unconditional setters. An identical zone-local constant can
    identify a superlink group without evaluating its numeric Lua value."""
    text = without_comments(text)
    mentions = LINK_TOKEN.findall(text)
    if not mentions:
        return {}, False
    updates = {}
    for event in ('onMobInitialize', 'onMobSpawn'):
        match = re.search(r'^entity\.' + event + r'\s*=\s*function\(mob\)\s*\n(.*?)^end\b', text, re.M | re.S)
        if not match or re.search(r'\b(if|for|while|repeat|function|return)\b', match[1]):
            continue
        for key, value in re.findall(r'^    mob:setMobMod\(xi\.mobMod\.(\w+),\s*(\d+|ID\.mob\.\w+)\)\s*$', match[1], re.M):
            key = key.lower()
            if key in LINK_MODS and (value.isdigit() or key == 'superlink'):
                updates[key] = int(value) if value.isdigit() else value
        for value in re.findall(r'^    mob:setLink\(([01])\)\s*$', match[1], re.M):
            updates['links'] = bool(int(value))
    if len(updates) != len(mentions):
        return {}, True
    return updates, False


def link_fields(record):
    state = record['state']
    mods = state['mob_mods']
    flags = (int(mods.get('no_link', 0) > 0) | (int(bool(mods.get('one_way_linking'))) << 1)
             | (int(record['special']) << 2) | (int(record['link_dynamic']) << 3))
    return (state['family'], record['allegiance'], mods.get('link_radius', 10),
            mods.get('sublink', 0), str(mods.get('superlink', 0)), flags)


def build(root):
    revision = subprocess.check_output(['git', '-C', str(root), 'rev-parse', 'HEAD'], text=True).strip()
    hashes, texts = {}, {}

    def read(path):
        if path in texts:
            return texts[path]
        data = (root / path).read_bytes()
        hashes[path] = hashlib.sha256(data).hexdigest()
        texts[path] = data.decode('utf-8')
        return texts[path]

    def load(path):
        return yaml.load(read(path), Loader=LOADER) or {}

    enum = load('data/enums/detects.yaml')['values']
    assert enum == {'none': 0, **FLAGS}, 'Review changed server detection flags'
    mod_ids = load('data/enums/mob_mod.yaml')['values']
    assert mod_ids['detection'] == 16 and all(mod_ids[k] == v for k, v in LINK_MODS.items())
    allegiances = load('data/enums/allegiance.yaml')['values']
    battlefield = load('data/enums/mob_type.yaml')['values']['battlefield']
    for path in ('src/map/utils/mobutils.cpp', 'src/map/zone_entities.cpp', 'src/map/entities/mob_entity.cpp',
                 'src/map/ai/controllers/mob_controller.cpp', 'src/common/utils.cpp', 'src/common/utils.h'):
        read(path)
    assert 'defaultMobMod(xi::MobMod::LinkRadius, 10)' in read('src/map/utils/mobutils.cpp')
    assert 'facing(loc.p, *pos, 64)' in read('src/map/entities/mob_entity.cpp')
    zones = load('data/enums/zone.yaml')['values']
    # Only components explicitly enabled in the pinned module list, in order.
    components = []
    for line in read('modules/init.txt').splitlines():
        name = line.split('#', 1)[0].strip().strip('/')
        if not name:
            continue
        parts = pathlib.PurePosixPath(name).parts
        candidate = root / 'modules' / (name if 'data' in parts else parts[0] + '/data')
        if candidate.is_dir() and candidate not in components:
            components.append(candidate)

    def document(path):
        result = load(path) if (root / path).exists() else {}
        for component in components:
            patch = component / path.removeprefix('data/')
            if patch.exists():
                result = merge_patch(result, load(patch.relative_to(root).as_posix()))
        return result

    species, species_id = {}, {}
    default = dict(detects=0, aggressive=False, true_detection=False, links=False, mob_mods={})
    for ecosystem in document('data/ecosystems.yaml')['ecosystems'].values():
        for family in ecosystem.get('families', {}).values():
            for name, spec in family.get('species', {}).items():
                value = layer(layer(layer(default, ecosystem), family), spec)
                value['family'] = family['id']
                species[name] = value
                species_id[spec['id']] = value

    pools = {int(r[0]): r for r in sql_rows(root, 'mob_pools')}
    pool_keys = {r[1].upper(): int(r[0]) for r in pools.values()}
    groups = {(int(r[2]), int(r[0])): (int(r[1]), int(r[9])) for r in sql_rows(root, 'mob_groups')}
    pool_detection = {int(r[0]): int(r[2]) for r in sql_rows(root, 'mob_pool_mods') if int(r[1]) == 16 and int(r[3]) == 1}
    for table in ('mob_pools', 'mob_groups', 'mob_pool_mods', 'mob_spawn_points', 'zone_settings'):
        read('sql/' + table + '.sql')
    zone_scripts = {int(r[0]): r[3] for r in sql_rows(root, 'zone_settings')}
    records = {}
    for r in sql_rows(root, 'mob_spawn_points'):
        sid = int(r[0]); zone = (sid >> 12) & 4095
        pool, allegiance = groups.get((zone, int(r[4])), (None, None))
        if pool not in pools:
            continue
        p = pools[pool]
        state = copy.deepcopy(species_id[int(p[3])])
        state.update(aggressive=p[11] != '0', true_detection=p[12] != '0', links=p[13] != '0')
        state['detects'] = pool_detection.get(pool, state['mob_mods'].get('detection', state['detects']))
        records[sid] = dict(id=sid, zone=zone, names=[r[3]], script=r[2], state=state,
                            allegiance=allegiance, special=bool(int(p[14]) & battlefield),
                            source='sql/mob_spawn_points.sql', pool=pool)

    zone_dirs = {p.parent.name for p in (root / 'data/zones').glob('*/mobs.yaml')}
    for component in components:
        zone_dirs.update(p.parent.name for p in (component / 'zones').glob('*/mobs.yaml'))
    for zone_name in sorted(zone_dirs):
        zone = zones[zone_name]
        path = f'data/zones/{zone_name}/mobs.yaml'
        doc = document(path)
        for name, template in doc.get('templates', {}).items():
            pool_keys[name.upper()] = template['id']
        for sid, spawn in doc.get('spawns', {}).items():
            # YAML reservations are not real monsters; keep SQL instance data.
            if not spawn or not spawn.get('template') or not any(k in spawn for k in ('at', 'region', 'path', 'circuit')):
                continue
            template = doc['templates'][spawn['template']]
            state = layer(layer(species[template['species']], template), spawn)
            state['detects'] = state['mob_mods'].get('detection', pool_detection.get(template['id'], state['detects']))
            script = spawn.get('script', spawn['template'])
            names = [template.get('display_name', spawn['template']).replace('_', ' ')]
            # FFXI's DAT name can use the source script name instead of a server
            # template's internal suffix. Require BOTH exact id and a known name.
            alias = script.replace('_', ' ')
            if alias not in names:
                names.append(alias)
            records[int(sid)] = dict(id=int(sid), zone=zone, names=names, script=script,
                                     allegiance=allegiances[template.get('allegiance', 'mob')],
                                     special='battlefield' in template.get('type', []),
                                     state=state, source=path, pool=template['id'])

    # Explicit legacy enum aliases need not match the new YAML template label
    # (GROUNDSKEEPER_WALL is template Groundskeeper_5128).
    for key, value in re.findall(r'^\s*([A-Z][A-Z0-9_]+)\s*=\s*(\d+)\s*[,\n]',
                                 without_comments(read('scripts/enum/mob_pool.lua')), re.M):
        pool_keys[key]=int(value)
    for record in records.values():
        assert ((record['id'] >> 12) & 4095) == record['zone'], 'Spawn ID belongs to a different zone'

    scripts = {}
    def facts(path, pool=None):
        key=(path,pool)
        if key not in scripts:
            scripts[key] = script_facts(read(path),pool,pool_keys) if (root / path).exists() else ({}, [])
        return scripts[key]

    link_scripts = {}
    def link_facts(path):
        if path not in link_scripts:
            link_scripts[path] = link_script_facts(read(path)) if (root / path).exists() else ({}, False)
        return link_scripts[path]

    shared_cautions = []
    # Audit all non-mob scripts and enabled module Lua for setters that cannot
    # be assigned to one spawn without executing server state.
    shared = list((root / 'scripts/globals').rglob('*.lua')) + list((root / 'scripts/mixins').rglob('*.lua'))
    shared += list((root / 'scripts/battlefields').rglob('*.lua'))
    shared += list((root / 'modules/phoenix').rglob('*.lua')) + list((root / 'modules/era/lua').rglob('*.lua'))
    for p in shared:
        path = p.relative_to(root).as_posix()
        text = without_comments(p.read_text(encoding='utf-8'))
        if 'xi.mobMod.DETECTION' in text or any(re.search(pattern, text) for pattern in PATTERNS.values()):
            read(path)
            shared_cautions.append(path)
    for record in records.values():
        zone_path = 'scripts/zones/' + zone_scripts[record['zone']]
        path = zone_path + '/mobs/' + record['script'] + '.lua'
        setters, caution = facts(path, record['pool'])
        record['state'].update(setters)
        record['scripts'] = [path] if setters or caution else []
        record['conditional'] = bool(caution)
        text = read(path) if (root / path).exists() else ''
        update, dynamic_link = link_facts(path)
        if 'links' in update:
            record['state']['links'] = update['links']
        record['state']['mob_mods'].update({k: v for k, v in update.items() if k in LINK_MODS})
        record['special'] |= 'dynamis' in zone_path.lower()
        record['link_dynamic'] = dynamic_link or 'mixins/families/apkallu' in text
        # Direct require dependencies and zone-level custom callbacks.
        references = re.findall(r"require\(['\"]([^'\"]+)['\"]\)", without_comments(text))
        related = [zone_path + '/Zone.lua'] + [ref + '.lua' for ref in references]
        if 'dynamis' in zone_path.lower():
            related += [p for p in shared_cautions if '/dynamis/' in p]
        if record['zone'] == 78:
            related += ['scripts/globals/einherjar/system.lua']
        if record['zone'] in (37, 38):
            related += [p for p in shared_cautions if '/battlefields/' in p]
        for dependency in related:
            if any(link_facts(dependency)):
                record['link_dynamic'] = True
            direct, dynamic = facts(dependency)
            if direct or dynamic:
                record['conditional'] = True
                record['scripts'].append(dependency)
        record['mask'] = mask(record['state'])

    audit = {'revision': revision, 'module_components': [p.relative_to(root).as_posix() for p in components],
             'policy': 'Exact zone/server-id plus source display or script name. YAML ecosystem/family/species/template/spawn inheritance, enabled module merge patches, SQL instance fallbacks/pool detection and literal unconditional lifecycle setters. Conditional/shared scripts remain labeled base estimates; no server code is executed.',
             'source_sha256': dict(sorted(hashes.items())), 'shared_script_cautions': sorted(shared_cautions)}
    grouped = collections.defaultdict(list)
    for record in records.values():
        grouped[(record['zone'], tuple(record['names']), record['mask'], record['conditional'], link_fields(record))].append(record['id'])
    audit['link_policy'] = 'Family, allegiance, sublink, link radius, superlink and directional restrictions. Known dynamic groups and battlefield/Dynamis state are uncertain. Runtime estimates direct links only.'
    audit['link_scripts'] = {k: v for k, v in sorted(link_scripts.items()) if any(v)}
    audit['counts'] = {'spawns': len(records), 'zones': len({r['zone'] for r in records.values()}),
                       'rules': len(grouped), 'conditional_spawns': sum(r['conditional'] for r in records.values())}
    audit['conditional_rules'] = [dict(zone=k[0], names=k[1], ids=sorted(v)) for k, v in sorted(grouped.items()) if k[3]]
    audit['static_script_overrides'] = [dict(id=r['id'], names=r['names'], files=r['scripts']) for r in records.values() if r['scripts'] and not r['conditional']]
    return revision, grouped, audit


def write(revision, grouped, audit, output):
    zones = collections.defaultdict(list)
    for (zone, names, bits, conditional, links), ids in sorted(grouped.items()):
        assert all(not re.search(r'[|\t\r\n]', name) for name in names)
        link_data = ','.join(map(str, links))
        zones[zone].append(f'{bits}\t{int(conditional)}\t{link_data}\t' + '|'.join(names) + '\t' + ','.join(map(str, sorted(ids))))
    lines = ['-- Generated by tools/build_detection.py; offline public definitions, not live server state.',
             'return { revision = ' + json.dumps(revision) + ', zones = {']
    for zone, rows in sorted(zones.items()):
        text = '\n'.join(rows) + '\n'
        assert ']=]' not in text
        lines += [f'    [{zone}] = [=[', text + ']=],']
    lines += ['} }', '']
    output.write_text('\n'.join(lines), encoding='utf-8', newline='\n')
    output.with_name(output.stem + '_audit.json').write_text(json.dumps(audit, indent=2) + '\n', encoding='utf-8', newline='\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('checkout', type=pathlib.Path)
    parser.add_argument('--output', type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[1] / 'swaggro_phoenix_detection.lua')
    args = parser.parse_args()
    revision, grouped, audit = build(args.checkout)
    write(revision, grouped, audit, args.output)
    print(json.dumps({'revision': revision, **audit['counts']}, indent=2))
