#!/usr/bin/env python3
import subprocess
import sys
import tempfile
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class NativeGlobalCompatibility(unittest.TestCase):
    def check_source(self, source, expected):
        with tempfile.TemporaryDirectory(prefix="atlas-native-global-") as temporary:
            path = Path(temporary) / "source.lua"
            path.write_text(source, encoding="utf-8")
            result = subprocess.run([sys.executable, str(ROOT / "tools/check_native_lua.py"), str(path)],
                                    text=True, capture_output=True, timeout=20)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        if expected:
            self.assertIn("Tables.any", result.stderr)

    def test_rejects_the_actual_missing_global_call(self):
        self.check_source("return next({})", 1)

    def test_rejects_a_missing_global_passed_as_a_function(self):
        self.check_source("local run=next; return run({})", 1)

    def test_preserves_native_iterator_methods(self):
        self.check_source("local iterator={next=function() return 1 end}; return iterator:next()", 0)

    def test_preserves_explicit_local_bindings(self):
        self.check_source("local next=function(value) return value[1] end; return next({1})", 0)

    def test_does_not_treat_fixture_text_or_comments_as_code(self):
        self.check_source('-- next({})\nlocal text="next({})"; return text', 0)

    def test_does_not_treat_an_ordinary_field_as_a_global(self):
        self.check_source("local node={next=2}; return node.next", 0)


if __name__ == "__main__":
    unittest.main()
