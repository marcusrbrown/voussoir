"""Tests of scripts/name-engine.py on small data packs. scripts/test.sh runs them."""
import gzip
import importlib.util
import pathlib
import struct
import sys
import tempfile
import unittest

# A cache beside the script would make the checkout look changed.
sys.dont_write_bytecode = True
ROOT = pathlib.Path(__file__).parent.parent
spec = importlib.util.spec_from_file_location("name_engine", ROOT / "scripts/name-engine.py")
engine = importlib.util.module_from_spec(spec)
spec.loader.exec_module(engine)


def pak(path: pathlib.Path, resources: dict[int, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(struct.pack("<IB3xHH", 5, 1, 0, 1) + struct.pack("<HI", 0, 18) + struct.pack("<HH", 9, 1))
    file = engine.Pak(path)
    file.header = struct.pack("<IB3xHH", 5, 1, len(resources), 1)
    file.resources = resources
    file.write()


class NameEngineTests(unittest.TestCase):
    def test_names(self):
        for old, new in {
            "About Cra": "About Voussoir", "$1Cra can check": "$1Voussoir can check", "ስለCra": "ስለVoussoir", "Cras": "Voussoirs", "Craを": "Voussoirを",
            "Crash in Cra's tab": "Crash in Voussoir's tab", "Crayon": "Crayon", "MaCra": "MaCra",
        }.items():
            self.assertEqual(engine.rename(old.encode()).decode(), new)
            self.assertEqual(gzip.decompress(engine.rename(gzip.compress(old.encode()))).decode(), new)

    def test_packs(self):
        with tempfile.TemporaryDirectory() as folder:
            resources = pathlib.Path(folder, "Resources")
            credit = gzip.compress("Copyright The Cra Authors".encode())
            pak(resources / "en.lproj/locale.pak", {1: b"About Cra", 7: credit})
            pak(resources / "da.lproj/locale.pak", {1: b"Om Cra", 7: "Ophavsret Cra".encode()})
            # A logo that is not one of Cra's.
            for name in engine.COUNTS:
                pak(resources / name, {3: b"\x89PNG"})
            with self.assertRaisesRegex(SystemExit, "has 0 pictures of Cra's logo, not 2"):
                engine.main(pathlib.Path(folder), ROOT / "resources/Voussoir.icns")
            english, danish = engine.Pak(resources / "en.lproj/locale.pak"), engine.Pak(resources / "da.lproj/locale.pak")
            self.assertEqual(english.resources, {1: b"About Voussoir", 7: credit})
            self.assertEqual(danish.resources, {1: b"Om Voussoir", 7: "Ophavsret Cra".encode()})
            self.assertEqual(english.aliases, struct.pack("<HH", 9, 1))


unittest.main()
