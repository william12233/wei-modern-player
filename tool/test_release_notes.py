import pathlib
import unittest

from release_notes import extract

SAMPLE = """# 更新紀錄

## 0.1.4-preview.1

- 預覽修正一
- 預覽修正二

## 0.1.3

- 正式版條列
"""


class ExtractTest(unittest.TestCase):
    def test_exact_version_section(self):
        self.assertEqual(
            extract(SAMPLE, "0.1.3"), "- 正式版條列\n")
        self.assertEqual(
            extract(SAMPLE, "0.1.4-preview.1"),
            "- 預覽修正一\n- 預覽修正二\n")

    def test_missing_version_is_none(self):
        self.assertIsNone(extract(SAMPLE, "0.1.4"))
        # A preview section must not satisfy its base version.
        self.assertIsNone(extract(SAMPLE, "0.1.4-preview.2"))

    def test_section_without_bullets_is_none(self):
        self.assertIsNone(extract("## 0.1.5\n\n只有文字\n", "0.1.5"))

    def test_repo_changelog_has_0_1_3(self):
        text = pathlib.Path(__file__).with_name("..").joinpath(
            "CHANGELOG.md").resolve().read_text(encoding="utf-8")
        notes = extract(text, "0.1.3")
        self.assertIsNotNone(notes)
        self.assertGreaterEqual(notes.count("\n- "), 5)


if __name__ == "__main__":
    unittest.main()
