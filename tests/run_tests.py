"""Runs the bridge tests from any folder: python tests/run_tests.py"""
import pathlib
import runpy
import sys

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
runpy.run_path(str(here / "test_bridge.py"), run_name="__main__")
