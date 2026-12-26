"""Exercise the release policy without modifying the working copy or running Xcode."""
import os
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Scripts"))
import release


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(temp.name)
        self.app = Path("Test.app")
        self.extension = self.app / "Contents/PlugIns/MaskingControl.appex"
        Path("App").mkdir()
        Path("Config").mkdir()
        release.PROJECT.mkdir()
        (release.PROJECT / "project.pbxproj").write_text("project")
        self.code = Path("App/View.swift")
        self.code.write_text("first")
        self.set_numbers("1.1.7", 10)
        self.write_info(self.app, "1.1.7", 10)
        self.write_info(self.extension, "1.1.7", 10)
        self.previous = release.current()
        release.HISTORY.write_text(self.previous.row() + "\n")

    def set_numbers(self, version, build):
        release.CONFIG.write_text(f"MARKETING_VERSION = {version}\nCURRENT_PROJECT_VERSION = {build}\n")

    def write_info(self, target, version, build):
        path = target / "Contents/Info.plist"
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_bytes(plistlib.dumps({"CFBundleShortVersionString": version, "CFBundleVersion": str(build)}))

    def test_rebuilding_unchanged_inputs_is_idempotent(self):
        Path("README.md").write_text("updated docs")
        self.assertEqual(release.prepare(), self.previous)
        release.verify(self.app, self.previous.row())
        self.assertEqual(release.HISTORY.read_text(), self.previous.row() + "\n")

    def test_changed_source_and_resource_each_get_new_numbers(self):
        self.code.write_text("second")
        with self.assertRaises(SystemExit):
            release.verify(self.app)
        plan = release.prepare()
        self.assertEqual((plan.name, plan.build), ("1.1.8", 11))
        self.assertEqual(release.prepare(), plan)  # retry after an interrupted compile
        self.write_info(self.app, plan.name, plan.build)
        with self.assertRaises(SystemExit):
            release.verify(self.app, plan.row())  # extension still has the old version
        self.assertEqual(release.last_release(), self.previous)
        self.write_info(self.extension, plan.name, plan.build)
        release.verify(self.app, plan.row())
        release.verify(self.app)
        self.assertEqual(release.last_release(), plan)
        Path("App/Icon.png").write_bytes(b"new icon")
        next_plan = release.prepare()
        self.assertEqual((next_plan.name, next_plan.build), ("1.1.9", 12))

    def test_version_or_build_alone_cannot_be_reused(self):
        self.set_numbers("1.2.0", 10)
        self.assertEqual(release.prepare()[:2], ((1, 2, 0), 11))
        self.set_numbers("1.1.7", 15)
        self.assertEqual(release.prepare()[:2], ((1, 1, 8), 15))
        self.set_numbers("1.1.6", 16)
        with self.assertRaises(SystemExit):
            release.prepare()

    def test_minor_release_keeps_its_name_then_advances_to_patch_one(self):
        self.set_numbers("1.2", 10)
        plan = release.prepare()
        self.assertEqual((plan.name, plan.build), ("1.2", 11))
        for bundle in (self.app, self.extension):
            self.write_info(bundle, "1.2", 11)
        release.verify(self.app, plan.row())
        self.assertEqual(release.prepare(), plan)
        release.verify(self.app)
        self.code.write_text("second")
        self.assertEqual(release.prepare()[:2], ((1, 2, 1), 12))

    def test_zero_patch_is_not_a_new_version(self):
        release.HISTORY.write_text("1.2\t11\tfirst\n1.2.0\t12\tsecond\n")
        with self.assertRaises(SystemExit):
            release.last_release()

    def test_change_during_compilation_cannot_be_recorded(self):
        stamp = release.prepare().row()
        self.code.write_text("changed mid-build")
        with self.assertRaises(SystemExit):
            release.verify(self.app, stamp)
        self.assertEqual(release.last_release(), self.previous)

    def test_history_rejects_repeated_numbers(self):
        for version, build in [("1.1.7", 11), ("1.1.8", 10)]:
            release.HISTORY.write_text(self.previous.row() + f"\n{version}\t{build}\tother\n")
            with self.assertRaises(SystemExit):
                release.last_release()


if __name__ == "__main__":
    unittest.main()
