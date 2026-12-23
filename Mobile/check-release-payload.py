"""Small negative controls for the release archive verifier. No SDK, network or keys."""
import hashlib
import importlib.util
import io
from pathlib import Path
import unittest
import warnings
import zipfile

spec = importlib.util.spec_from_file_location("payload", Path(__file__).with_name("verify-release-payload.py"))
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)


def oid(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()


def actual(entries):
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w") as z, warnings.catch_warnings():
        warnings.simplefilter("ignore", UserWarning)  # Deliberate duplicate member in one case.
        for name, data in entries:
            z.writestr("assets/"+name, data)
    with zipfile.ZipFile(stream) as z:
        return p.compare(z, "assets/", {"a": oid(b"12"), "b": oid(b"34")}, "sha1")


class ArchiveTests(unittest.TestCase):
    def test_native_catalogue_is_required_at_the_bundle_root(self):
        required = [
            "Web/station-directory/overviews/index.json", "Web/station-directory/line-entry-pins.json",
            "Web/station-directory/paths/index.json", "Web/station-directory/sections/index.json",
            "Web/station-directory/paper-scan.js", "Sources/RailwayAtlas/Resources/atlas-guide.json",
        ]
        catalogue = "Web/data/timetable-editions.json"
        for platform in ("ios", "mac"):
            files = dict.fromkeys(required, oid(b"fixture"))
            with self.subTest(platform=platform), self.assertRaises(ValueError):
                p.slots(platform, files)
            files[catalogue] = oid(b"edition")
            files["Web/satellite-labels/frontiers/example.json"] = oid(b"border")
            self.assertEqual(p.slots(platform, files)["frontiers/example.json"], oid(b"border"))
            expected = p.slots(platform, files)
            self.assertEqual(expected["timetable-editions.json"], oid(b"edition"))
            prefix = "Payload/Atlas.app/" if platform == "ios" else "Atlas.app/Contents/Resources/"
            with io.BytesIO() as buf:
                with zipfile.ZipFile(buf, "w") as z:
                    z.writestr(prefix + "data/timetable-editions.json", b"edition")
                with zipfile.ZipFile(buf) as z:
                    bad = p.compare(z, prefix, {"timetable-editions.json": oid(b"edition")}, "sha1")
                self.assertEqual(bad["missing"], ["timetable-editions.json"])

    def test_exact_resources(self):
        self.assertFalse(any(actual([("a", b"12"), ("b", b"34")]).values()))

    def test_missing(self):
        self.assertEqual(actual([("a", b"12")])["missing"], ["b"])

    def test_same_size_substitution(self):
        self.assertEqual(actual([("a", b"13"), ("b", b"34")])["changed"], ["a"])

    def test_conflicting_duplicate_even_when_last_entry_matches(self):
        self.assertEqual(actual([("a", b"xx"), ("a", b"12"), ("b", b"34")])["duplicate"], ["assets/a"])

    def ident(self, version="1.0.0", code="100000022", signer=None, expected=None):
        cert = "Signer #1 certificate SHA-256 digest: " + (signer or "0"*64)
        badging = f"package: name='app.railwayatlas.android' versionCode='{code}' versionName='{version}'\n"
        return p.android_identity(badging, cert, "1.0.0", 100000022, expected)[1]

    def test_matching_identity(self):
        self.assertEqual(self.ident(expected="0"*64), [])

    def test_older_version_or_build(self):
        self.assertTrue(self.ident(version="0.9.0"))
        self.assertTrue(self.ident(code="100000021"))

    def test_resigned_package_with_correct_version(self):
        self.assertIn("Android signer does not match the required certificate",
                      self.ident(signer="a"*64, expected="b"*64))

    def test_unverified_certificate(self):
        self.assertIn("No verified Android signer digest", self.ident(signer="invalid"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
