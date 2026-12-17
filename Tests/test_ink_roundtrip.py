"""Exercise the optional paired-PDF checker using only locally generated files."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import pymupdf as pdf


CHECK = Path(__file__).resolve().parents[1] / "scripts/check-ink-roundtrip"


class InkRoundtripTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.source = Path(folder.name) / "source.pdf"
        self.export = Path(folder.name) / "export.pdf"
        with pdf.open() as doc:
            page = doc.new_page(width=600, height=800)
            original = page.add_ink_annot([[(50, 20), (250, 20)]])
            original.update()
            doc.save(self.source)

    def export_ink(self, *, remove=False, modify=False, blank=False, drop_path=False):
        shutil.copyfile(self.source, self.export)
        with pdf.open(self.export) as doc:
            page = doc[0]
            original = next(page.annots())
            if remove:
                page.delete_annot(original)
            if blank:
                normal = doc.xref_get_key(original.xref, "AP/N")[1]
                doc.update_stream(int(normal.split()[0]), b"q Q")
            if modify:
                original.set_colors(stroke=(0, 1, 0))
                original.update()
            ink = page.add_ink_annot([[(50, 40), (250, 40)], [(300, 40), (308, 40)]])
            ink.update()
            if drop_path:
                # Retain the full appearance. Losing just eight points passes
                # the overall area threshold when an editor replaces it.
                doc.xref_set_key(ink.xref, "InkList", "[[50 760 250 760]]")
            doc.saveIncr()
        self.assertTrue(self.export.read_bytes().startswith(self.source.read_bytes()))

    def check(self, *args):
        return subprocess.run([CHECK, self.source, self.export, "--page", "1", "--expect-ink", "1", *args],
                              capture_output=True, text=True)

    def test_only_new_ink_counts_and_inputs_unchanged(self):
        self.export_ink()
        before = self.source.read_bytes(), self.export.read_bytes()
        result = self.check("--expect-paths", "2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(before, (self.source.read_bytes(), self.export.read_bytes()))

    def test_subpoint_strip_allows_round_caps(self):
        shutil.copyfile(self.source, self.export)
        with pdf.open(self.export) as doc:
            page = doc[0]
            ink = page.add_ink_annot([[(150.5, 93.4), (150.5, 95.6)]])
            ink.set_border(width=0.8)
            ink.update()
            normal = int(doc.xref_get_key(ink.xref, "AP/N")[1].split()[0])
            box = "[150.1 704 150.9 707]"
            doc.xref_set_key(ink.xref, "Rect", box)
            doc.xref_set_key(normal, "BBox", box)
            doc.update_stream(normal, b"150.1 704 .8 3 re f")
            doc.saveIncr()
        result = self.check("--expect-paths", "1")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_detects_lost_small_fragment(self):
        self.export_ink(drop_path=True)
        self.assertEqual(self.check().returncode, 0)
        result = self.check("--expect-paths", "2")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Expected 2 editable paths, found 1", result.stderr)

    def test_detects_original_removed_in_increment(self):
        self.export_ink(remove=True)
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing original annotation", result.stderr)

    def test_detects_overwritten_appearance(self):
        self.export_ink(blank=True)
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Changed original annotation", result.stderr)

    def test_detects_lost_nested_ink(self):
        # Translucent ink can draw through a Form inside the normal appearance.
        with pdf.open(self.source) as doc:
            page = doc[0]
            original = next(page.annots())
            original.set_opacity(0.5)
            original.update()
            normal = int(doc.xref_get_key(original.xref, "AP/N")[1].split()[0])
            form = doc.get_new_xref()
            doc.update_object(form, "<<>>")
            doc.xref_copy(normal, form)
            doc.xref_set_key(normal, "Resources", f"<< /XObject << /Fm0 {form} 0 R >> >>")
            doc.update_stream(normal, b"q /Fm0 Do Q")
            doc.saveIncr()

        self.export_ink()
        clean = self.check()
        self.assertEqual(clean.returncode, 0, clean.stderr)
        with pdf.open(self.export) as doc:
            page = doc[0]
            original = next(page.annots())
            self.assertTrue(any(original.get_pixmap(alpha=True).samples[3::4]))
            doc.update_stream(form, b"q Q")
            doc.saveIncr()
        with pdf.open(self.export) as doc:
            page = doc[0]
            self.assertFalse(any(next(page.annots()).get_pixmap(alpha=True).samples[3::4]))
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Changed original annotation", result.stderr)

    def test_detects_original_replaced_in_increment(self):
        self.export_ink(modify=True)
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Changed original annotation", result.stderr)


if __name__ == "__main__":
    unittest.main()
