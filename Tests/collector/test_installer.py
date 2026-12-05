"""Tests for installer.py: validation, unpacking, merging and the .lab files.

    python3 -m unittest discover -s Tests/collector -v

Nothing here touches the network: downloads and git are exercised on the Pi.
"""
import importlib.util
import io
import json
import os
import tarfile
import tempfile
import unittest
import zipfile

HERE = os.path.dirname(__file__)
spec = importlib.util.spec_from_file_location(
    "installer", os.path.join(HERE, "..", "..", "Sources", "LabMonitor", "Resources", "installer.py"))
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


def read(*parts):
    with open(os.path.join(*parts)) as f:
        return f.read()


def tar_with(path, files):
    with tarfile.open(path, "w:gz") as t:
        for name, data in files.items():
            info = tarfile.TarInfo(name)
            info.size = len(data)
            t.addfile(info, io.BytesIO(data))


class Validation(unittest.TestCase):
    def test_rejects_bad_ids_urls_and_ports(self):
        for recipe in [{"id": "../etc"}, {"id": "My App"}, {"id": ""},
                       {"id": "ok", "url": "file:///etc/passwd"},
                       {"id": "ok", "web_port": 70000}, {"id": "ok", "web_port": "80"}]:
            with self.assertRaises(installer.InstallError, msg=recipe):
                installer.validate(recipe)

    def test_accepts_a_normal_recipe(self):
        self.assertEqual(installer.validate({"id": "my-app-2", "url": " https://example.com/a.tar.gz ", "web_port": 8080}),
                         ("my-app-2", "https://example.com/a.tar.gz"))


class Unpacking(unittest.TestCase):
    def test_tarball_with_one_top_folder_is_lifted(self):
        with tempfile.TemporaryDirectory() as d:
            tar_with(os.path.join(d, ".download"), {"app-1.0/compose.yaml": b"services: {}\n", "app-1.0/README": b"hi"})
            installer.unpack(os.path.join(d, ".download"), d, "app-1.0.tar.gz")
            self.assertEqual(sorted(os.listdir(d)), ["README", "compose.yaml"])

    def test_tarball_escaping_the_folder_is_refused(self):
        with tempfile.TemporaryDirectory() as d:
            tar_with(os.path.join(d, ".download"), {"../evil": b"x"})
            with self.assertRaises(Exception):
                installer.unpack(os.path.join(d, ".download"), d, "x.tar.gz")
            self.assertFalse(os.path.exists(os.path.join(os.path.dirname(d), "evil")))

    def test_zip_is_unpacked(self):
        with tempfile.TemporaryDirectory() as d:
            with zipfile.ZipFile(os.path.join(d, ".download"), "w") as z:
                z.writestr("a.txt", "1")
                z.writestr("b/c.txt", "2")
            installer.unpack(os.path.join(d, ".download"), d, "x.zip")
            self.assertEqual(sorted(os.listdir(d)), ["a.txt", "b"])

    def test_plain_file_keeps_its_name(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, ".download"), "w") as f:
                f.write("services: {}\n")
            installer.unpack(os.path.join(d, ".download"), d, "compose.yaml")
            self.assertEqual(os.listdir(d), ["compose.yaml"])


class Installing(unittest.TestCase):
    def test_merge_keeps_existing_files(self):
        with tempfile.TemporaryDirectory() as src, tempfile.TemporaryDirectory() as dest:
            for root, files in [(src, {"compose.yaml": "new", "data/new.db": "n"}), (dest, {"data/old.db": "keep", "compose.yaml": "mine"})]:
                for name, text in files.items():
                    os.makedirs(os.path.dirname(os.path.join(root, name)), exist_ok=True)
                    with open(os.path.join(root, name), "w") as f:
                        f.write(text)
            installer.merge(src, dest)
            self.assertEqual(read(dest, "compose.yaml"), "mine")
            self.assertEqual(sorted(os.listdir(os.path.join(dest, "data"))), ["new.db", "old.db"])

    def test_install_without_url_writes_lab_files_and_runs_setup(self):
        with tempfile.TemporaryDirectory() as apps:
            installer.APPS_DIR = apps
            installer.install({"id": "hello", "name": "Hello", "web_port": 8080,
                               "setup": "echo ready > setup-ran\n", "update": "", "stop": "echo bye"})
            folder = os.path.join(apps, "hello")
            self.assertEqual(read(folder, "setup-ran").strip(), "ready")
            self.assertEqual(json.loads(read(folder, ".lab", "app.json"))["web_port"], 8080)
            self.assertEqual(read(folder, ".lab", "update.sh"), "")
            self.assertIn("set -e\necho bye", read(folder, ".lab", "stop.sh"))
            with self.assertRaises(installer.InstallError):
                installer.install({"id": "hello", "name": "Hello"})

    def test_recipe_files_are_written_before_setup(self):
        with tempfile.TemporaryDirectory() as apps:
            installer.APPS_DIR = apps
            installer.install({"id": "web", "name": "Web", "files": {"compose.yaml": "services: {}", ".env": "A=1"},
                               "setup": "test -f compose.yaml && test -f .env"})
            self.assertEqual(read(apps, "web", "compose.yaml"), "services: {}\n")

    def test_file_names_cannot_leave_the_folder(self):
        for name in ["../x", "a/b", ".lab", ".", ""]:
            with self.assertRaises(installer.InstallError, msg=name):
                installer.validate({"id": "ok", "files": {name: ""}})

    def test_failing_setup_reports_its_output_and_keeps_the_app(self):
        with tempfile.TemporaryDirectory() as apps:
            installer.APPS_DIR = apps
            with self.assertRaises(installer.InstallError) as e:
                installer.install({"id": "broken", "name": "Broken", "setup": "echo step one\nfalse\necho never"})
            self.assertIn("step one", str(e.exception))
            self.assertNotIn("never", str(e.exception))
            self.assertTrue(os.path.exists(os.path.join(apps, "broken", ".lab", "app.json")))


if __name__ == "__main__":
    unittest.main()
