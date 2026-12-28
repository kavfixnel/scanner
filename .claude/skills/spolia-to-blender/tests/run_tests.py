"""Runs the unit tests inside Blender: scripts/run.sh test [name ...]

A name is a test module, class or method, such as test_kit or test_kit.Parts.test_box. No scan is needed: the tests
make their own small recording of an invented room, whose true measurements are known.
"""
import os, sys, unittest

here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [here, os.path.join(here, '..', 'scripts')]
names = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
loader = unittest.defaultTestLoader
suite = loader.loadTestsFromNames(names) if names else loader.discover(here, 'test_*.py')
result = unittest.TextTestRunner(verbosity=1, buffer=True).run(suite)
sys.stdout.flush(); sys.stderr.flush()
os._exit(0 if result.wasSuccessful() and result.testsRun else 1)
