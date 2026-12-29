"""Extract range facts and spawn identities; requires PyYAML at build time only."""
import json
import pathlib
import sys
import yaml


def ranges(node):
    mods = (node.get('attributes') or {}).get('mob_mods') or {}
    result = {}
    for field in ('sight', 'sound', 'magic'):
        value = mods.get(field + '_range')
        if value is not None:
            if not isinstance(value, (int, float)) or not 0 < value <= 100:
                raise ValueError(f'Review unsupported {field} range: {value}')
            result[field] = value
    return result


def read(root):
    def load(path):
        return yaml.load((root / path).read_text(encoding='utf-8'), Loader=getattr(yaml, 'CSafeLoader', yaml.SafeLoader)) or {}

    enums = load('data/enums/mob_mod.yaml')['values']
    assert enums['sight_range'] == 4 and enums['sound_range'] == 5 and enums['magic_range'] == 72
    species, species_ids = {}, {}
    for eco in load('data/ecosystems.yaml')['ecosystems'].values():
        for family in eco.get('families', {}).values():
            for name, spec in family.get('species', {}).items():
                species[name] = {**ranges(eco), **ranges(family), **ranges(spec)}
                species_ids[spec['id']] = species[name]
    records = []
    for path in sorted((root / 'data/zones').glob('*/mobs.yaml')):
        filename = path.relative_to(root).as_posix()
        doc = load(filename)
        for sid, spawn in doc.get('spawns', {}).items():
            if not spawn or not spawn.get('template'):
                continue
            name = spawn['template']
            template = doc['templates'][name]
            inherited = species[template['species']]
            values = {**inherited, **ranges(template), **ranges(spawn)}
            records.append(dict(id=int(sid), name=template.get('display_name', name).replace('_', ' '),
                                script=spawn.get('script', name), source=filename,
                                inherited=bool(inherited), **values))
    return dict(spawns=records, species=species_ids)


if __name__ == '__main__':
    json.dump(read(pathlib.Path(sys.argv[1])), sys.stdout)
