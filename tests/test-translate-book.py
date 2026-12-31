#!/usr/bin/env python3
"""Offline integration tests for the generated worker (requires PyMuPDF)."""
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import pymupdf


class BookTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sandbox = tempfile.TemporaryDirectory()
        cls.home = Path(cls.sandbox.name) / "home"
        cls.home.mkdir()
        repo = Path(__file__).resolve().parents[1]
        subprocess.run(
            ["bash", "-ec",
             r'source <(sed "/^trap .*Installation stopped/,\$d" "$1"); install_book_tools',
             "test", str(repo / "install.sh")],
            env={**os.environ, "HOME": str(cls.home)},
            check=True,
        )
        cls.installed = cls.home / ".localenv" / "translator" / "books"
        spec = importlib.util.spec_from_file_location(
            "localenv_book_worker", cls.installed / ".localenv" / "translate_book.py"
        )
        cls.worker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.worker)

    @classmethod
    def tearDownClass(cls):
        cls.sandbox.cleanup()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.books = Path(self.temp.name) / "books"
        (self.books / "input").mkdir(parents=True)
        (self.books / "output").mkdir()
        shutil.copytree(self.installed / ".localenv", self.books / ".localenv")
        self.source = self.books / "input" / "sample.pdf"
        self.toc = [[1, "Chapter 1", 1], [2, "Limits 2", 2], [2, "Example 3", 3], [1, "Chapter 4", 4]]
        with pymupdf.open() as doc:
            for i in range(4):
                p = doc.new_page(width=240, height=320)
                p.insert_text((20, 40), f"Source page {i+1}")
            doc.set_toc(self.toc)
            doc.save(self.source)
        self.original_hash = self.worker.digest(self.source)

    def tearDown(self):
        self.temp.cleanup()

    def test_profiles(self):
        for name in ["general-en-tr", "academic-en-tr", "technical-en-tr", "math-en-tr", "active-calculus"]:
            self.worker.read_profile(self.books, name)
        a = self.worker.read_profile(self.books, "active-calculus")
        b = self.worker.read_profile(self.books, "math-en-tr")
        self.assertEqual(a.pop("prepare"), "active-calculus")
        self.assertEqual(b.pop("prepare"), "none")
        self.assertEqual(a, b)
        self.assertEqual(a["min_text_length"], 5)
        self.assertEqual(a["short_line_split_factor"], 0.95)

    def test_page_selection_and_toc(self):
        self.assertEqual(self.worker.selected_pages("2-3,4", 4), [2, 3, 4])
        for value in ["0", "2,2", "3-2", "2,1", "1-9", "a"]:
            with self.assertRaises(self.worker.BookError):
                self.worker.selected_pages(value, 4)
        self.assertEqual(self.worker.remap_toc(self.toc, [2, 3]), [[1, "Limits 2", 1], [1, "Example 3", 2]])

    def test_plan_and_prepare(self):
        self.assertEqual(self.worker.main(["sample.pdf", "--plan"], self.books), 0)
        self.assertFalse(list((self.books / "output").iterdir()))
        self.assertEqual(self.worker.main(["sample.pdf", "--prepare-only"], self.books), 0)
        prepared = self.books / "output" / "sample-general-en-tr" / "input" / "sample-prepared.pdf"
        self.assertEqual(self.worker.digest(prepared), self.original_hash)
        self.assertEqual(self.worker.digest(self.source), self.original_hash)
        with self.assertRaises(self.worker.BookError):
            self.worker.main(["sample.pdf", "--prepare-only"], self.books)

    def test_subset_exact(self):
        self.assertEqual(self.worker.main(
            ["sample.pdf", "--pages", "2-3", "--profile", "math-en-tr", "--prepare-only"], self.books
        ), 0)
        prepared = self.books / "output" / "sample-math-en-tr-selected" / "input" / "sample-prepared.pdf"
        with pymupdf.open(prepared) as doc:
            self.assertEqual(len(doc), 2)
            self.assertEqual(doc.get_toc(), [[1, "Limits 2", 1], [1, "Example 3", 2]])
        self.assertEqual(self.worker.digest(self.source), self.original_hash)

    def test_recipe_refuses_unrelated_document(self):
        with self.assertRaises(self.worker.BookError):
            self.worker.main(["sample.pdf", "--profile", "active-calculus", "--prepare-only"], self.books)
        self.assertEqual(self.worker.digest(self.source), self.original_hash)
        self.assertFalse(list((self.books / "output").rglob("*.pdf")))

    def test_output_and_bookmarks(self):
        def fake_engine(profile, prepared, output, part_size, key):
            mono, dual = self.worker.output_pdfs(prepared, output)
            shutil.copyfile(prepared, mono)
            with pymupdf.open(prepared) as src, pymupdf.open() as doc:
                for i, page in enumerate(src):
                    r = page.rect
                    new = doc.new_page(width=2*r.width, height=r.height)
                    new.show_pdf_page(pymupdf.Rect(0, 0, r.width, r.height), src, i)
                    new.show_pdf_page(pymupdf.Rect(r.width, 0, 2*r.width, r.height), src, i)
                doc.save(dual)
            (output / "translation.log").write_text("mock engine")
        def fake_api(path, key, payload=None, timeout=600):
            if path == "/models":
                return {"data": [{"id": self.worker.MODEL}]}
            title = payload["messages"][1]["content"]
            translated = {"Limits 2": "Limitler 2", "Example 3": "Örnek 3"}[title]
            return {"choices": [{"finish_reason": "stop", "message": {"content": translated}}]}
        with mock.patch.object(self.worker, "get_secret", return_value="test-key"), \
             mock.patch.object(self.worker, "api_request", side_effect=fake_api), \
             mock.patch.object(self.worker, "run_pdf2zh", side_effect=fake_engine):
            self.assertEqual(self.worker.main([
                "sample.pdf", "--pages", "2-3", "--output-name", "mocked"
            ], self.books), 0)
        output = self.books / "output" / "mocked"
        summary = json.loads((output / "result.json").read_text())
        self.assertEqual(summary["page_count"], 2)
        self.assertEqual(summary["source_pdf_pages"], [2, 3])
        self.assertEqual(summary["status"], "completed")
        self.assertFalse(summary["semantic_translation_verified"])
        self.assertEqual(len(summary["files"]), 5)
        with pymupdf.open(output / "sample-prepared.tr.mono.bookmarks-tr.pdf") as result:
            self.assertEqual(result.get_toc(), [[1, "Limitler 2", 1], [1, "Örnek 3", 2]])
        self.assertEqual(self.worker.digest(self.source), self.original_hash)

    def test_bookmark_fallback(self):
        with mock.patch.object(self.worker, "api_request", return_value={
            "choices": [{"finish_reason": "stop", "message": {"content": "Bölüm"}}]
        }):
            result, fallback = self.worker.translate_toc([[1, "Chapter 2", 1]], "dummy")
        self.assertEqual(result, [[1, "Chapter 2", 1]])
        self.assertEqual(fallback, [1])

    def test_output_counts_refused(self):
        mono, dual = self.worker.output_pdfs(self.source, self.books / "output")
        shutil.copyfile(self.source, mono)
        with pymupdf.open() as doc:
            doc.new_page()
            doc.save(dual)
        with self.assertRaises(self.worker.BookError):
            self.worker.validate_output(self.source, mono, dual)


if __name__ == "__main__":
    unittest.main()
