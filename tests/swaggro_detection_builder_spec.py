"""Build-time regressions for source inheritance and safe static interpretation."""
import importlib.util
import pathlib
import unittest

root=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('detection_builder',root/'swaggro/tools/build_detection.py')
b=importlib.util.module_from_spec(spec); spec.loader.exec_module(b)

class DetectionBuilder(unittest.TestCase):
    def test_module_patch_semantics(self):
        before={'a':{'sense':['sight'],'enabled':True,'remove':4},'spawns':{1:{'at':[1,2,3]}}}
        after=b.merge_patch(before,{'a':{'sense':[],'enabled':False,'remove':None},'spawns':{1:None}})
        self.assertEqual(after,{'a':{'sense':[],'enabled':False},'spawns':{}})
        self.assertEqual(before['a']['sense'],['sight'])

    def test_detects_replaces_parent_and_false_is_authoritative(self):
        base=dict(detects=3,aggressive=True,true_detection=True,links=True,mob_mods={'detection':2})
        state=b.layer(base,{'attributes':{'detects':['magic','ability'],'behaviors':{'aggressive':False},'mob_mods':{'sight_range':30}}})
        self.assertEqual(state['detects'],96)
        self.assertFalse(state['aggressive']); self.assertTrue(state['true_detection'])
        self.assertEqual(state['mob_mods'],{'detection':2,'sight_range':30})
        self.assertEqual(b.layer(state,{'attributes':{'detects':[]}})['detects'],0)

    def test_true_hearing_never_invents_sight(self):
        flags=b.mask(dict(detects=2|32|64,aggressive=True,links=False,true_detection=True))
        self.assertTrue(flags & b.FIELDS['TrueSound'])
        self.assertFalse(flags & b.FIELDS['TrueSight']); self.assertFalse(flags & b.FIELDS['Sight'])

    def test_unconditional_literal_lifecycle(self):
        script='entity.onMobInitialize = function(mob)\n    mob:setMobMod(xi.mobMod.DETECTION, bit.bor(xi.detects.SIGHT, xi.detects.HEARING)) -- comment\n    mob:setTrueDetection(true)\nend\n'
        script+='entity.onMobSpawn = function(mob)\n    mob:setAggressive(false)\nend\n'
        self.assertEqual(b.script_facts(script),({'detects':3,'aggressive':False,'true_detection':True},[]))
        self.assertEqual(b.detection_expression('0x040'),64)
        self.assertIsNone(b.detection_expression('arbitraryFunction()'))

    def test_conditional_and_computed_values_are_cautions(self):
        for script in [
            'entity.onMobSpawn = function(mob)\n    if active then\n        mob:setAggressive(true)\n    end\nend',
            'mob:setMobMod(xi.mobMod.DETECTION, calculate())',
            'mob:addMobMod(xi.mobMod.DETECTION, 1)',
            'mobMods = { [xi.mobMod.DETECTION] = xi.detects.HEARING }',
        ]:
            static,caution=b.script_facts(script)
            self.assertEqual(static,{}); self.assertTrue(caution)
        self.assertEqual(b.script_facts('-- mob:setAggressive(true)'),({},[]))

    def test_pool_condition_is_resolved_by_identity(self):
        script='entity.onMobInitialize = function(mob)\n    if mob:getPool() == xi.mobPool.WALL then\n        mob:setMobMod(xi.mobMod.DETECTION, bit.bor(xi.detects.SIGHT, xi.detects.MAGIC))\n    end\nend'
        self.assertEqual(b.script_facts(script,7,{'WALL':7}),({'detects':33},[]))
        self.assertEqual(b.script_facts(script,8,{'WALL':7}),({},[]))
        self.assertTrue(b.script_facts(script)[1])

    def test_sql_escaped_names_and_commas(self):
        self.assertEqual(b.sql_values("1,'A,B','King\\'s','A''B'"),['1','A,B',"King's","A'B"])
        with self.assertRaises(ValueError): b.sql_values("1,'broken")

    def test_link_setters_are_static_only(self):
        script = 'entity.onMobInitialize = function(mob)\n    mob:setMobMod(xi.mobMod.SUPERLINK, ID.mob.BOSS)\n    mob:setMobMod(xi.mobMod.NO_LINK, 0)\n    mob:setLink(1)\nend'
        self.assertEqual(b.link_script_facts(script), ({'superlink':'ID.mob.BOSS','no_link':0,'links':True}, False))
        for expr in ('mob:getTargID()', 'ID.mob.BOSS + 1'):
            self.assertEqual(b.link_script_facts(script.replace('ID.mob.BOSS',expr)), ({},True))
        self.assertEqual(b.link_script_facts('if awake then mob:setLink(0) end'), ({},True))
        self.assertEqual(b.link_script_facts('-- mob:setLink(0)'), ({},False))

if __name__=='__main__': unittest.main()
