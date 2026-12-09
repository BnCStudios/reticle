"""Closed comparator controls; authored only and never part of CSS score."""
import importlib.util
from pathlib import Path
from types import SimpleNamespace
import unittest

spec=importlib.util.spec_from_file_location("static_census",Path(__file__).with_name("static-census.py"))
mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)

def stock_status(t,r,op):
    if any(all(lo==hi for lo,hi in x[1]) for x in (t,r)):
        return {"status":"inconclusive_uniform_raster"}
    return {"status":"not_used"}
W=SimpleNamespace(WIDTH=4,HEIGHT=4,pair_status=stock_status)
def solid(code,alpha=255,n=16):
    return mod.Raster(bytes(code)*n,tuple((v,v) for v in code),(alpha,alpha))
def observe(a,b,op="==",metadata=None):
    return mod.raster_relation(W,a,b,{"operator":op,"metadata":metadata or {}})
class Colors(unittest.TestCase):
    def test_four_matching_opaque_green(self):
        a=solid((0,128,0))
        n=observe(a,a); c=observe(a,a)
        self.assertTrue(mod.confirm_solid_relation({"native":n,"chromium":c}))
        self.assertEqual(n["solid_rgba"],[0,128,0,255])
        self.assertEqual(n["status"],"pass")
    def test_achromatic_and_nearwhite_withheld(self):
        for color in [(255,255,255),(0,0,0),(30,30,30),(255,255,254)]:
            a=solid(color)
            self.assertEqual(observe(a,a)["status"],"inconclusive_uniform_raster")
    def test_transparent_and_partial_viewport_withheld(self):
        for a in [solid((0,128,0),254),solid((0,128,0),255,15)]:
            self.assertEqual(observe(a,a)["status"],"inconclusive_uniform_raster")
    def test_heterogeneous_and_inequality_withheld(self):
        a=solid((0,128,0)); b=solid((128,0,0))
        self.assertEqual(observe(a,b)["status"],"inconclusive_uniform_raster")
        self.assertEqual(observe(a,a,"!=")["status"],"inconclusive_uniform_raster")
        self.assertEqual(observe(a,a,metadata={"fuzzy":[[None,[[0,1],[0,1]]]]})["status"],"inconclusive_uniform_raster")
    def test_engine_color_or_buffer_disagreement_withheld(self):
        a=solid((0,128,0)); b=solid((0,129,0))
        n=observe(a,a); c=observe(b,b)
        self.assertFalse(mod.confirm_solid_relation({"native":n,"chromium":c}))
        c=observe(a,a); c["reference_rgb_sha256"]="0"*64
        self.assertFalse(mod.confirm_solid_relation({"native":n,"chromium":c}))

if __name__=="__main__":unittest.main()
