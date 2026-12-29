from __future__ import annotations

import re
import unittest
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SCRIPT_PATH = PROJECT_ROOT / "scripts" / "侧墙等宽校正工具.ms"
BATCH_SMOKE_PATH = PROJECT_ROOT / "tests" / "侧墙等宽校正工具_批处理加载检查.ms"


def maxscript_section(source: str, start: str, end: str) -> str:
    return source.split(start, 1)[1].split(end, 1)[0]


class SideWallWidthNormalizerTests(unittest.TestCase):
    def test_maxscript_keeps_length_mode_and_adds_width_compensation(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")

        self.assertIn('labels:#("统一线段长度", "实际宽度补偿")', source)
        self.assertIn("default:1", source)
        self.assertIn("applyReferenceLength", source)
        self.assertIn("applyReferenceWidth", source)
        self.assertIn("miterOffset", source)
        self.assertIn("maxActualWidthError", source)
        self.assertRegex(source, r'checkbox\s+chkBackup\s+"应用前保留备份复制件（可选）"[^\n]*\bchecked:false\b')
        self.assertNotRegex(source, r"(?i)\bchkTestCopy\b")
        self.assertNotIn("只生成测试复制件", source)
        self.assertIn('button btnApply "直接应用到当前模型"', source)
        self.assertIn('undo "侧墙等宽校正（当前模型）" on', source)
        self.assertIn("maxCandidateLengthError", source)
        self.assertNotIn("copy componentEdgeIds", source)
        self.assertNotIn("copy unvisited", source)

    def test_rollout_and_batch_entrypoint(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")
        batch_smoke = BATCH_SMOKE_PATH.read_text(encoding="utf-8")

        self.assertIn('rollout xxSideWallEqualWidthCorrectorRollout "侧墙等宽校正"', source)
        self.assertIn('scripts\\侧墙等宽校正工具.ms', batch_smoke)

    def test_multiselect_average_width_is_independent_and_undoable(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")

        self.assertIn('button btnAverageSelected "按所选循环边的平均宽度统一"', source)
        self.assertIn("fn buildSelectedEdgeComponents", source)
        self.assertIn("fn componentProjectionSpan", source)
        self.assertIn("fn componentWidthAxisData", source)
        self.assertIn("fn analyzeSelectedWidthLoops", source)
        self.assertIn("fn applySelectedWidthLoopsAverage", source)
        self.assertIn('undo "侧墙等宽校正（多选边平均）" on', source)

        analysis = maxscript_section(
            source, "fn analyzeSelectedWidthLoops", "fn maxSelectedLoopWidthError"
        )
        apply_average = maxscript_section(
            source, "fn applySelectedWidthLoopsAverage", "fn applyReferenceLength"
        )
        handler = maxscript_section(source, "on btnAverageSelected pressed do", "on btnRestore pressed do")
        self.assertIn("buildSelectedEdgeComponents selectedEdges", analysis)
        self.assertIn("componentWidthAxisData obj selectedEdges component", analysis)
        self.assertIn("totalWidth / selectedLoops.count", analysis)
        self.assertIn("try (edgeData = getEdgeDataByIdCore obj edgeId) catch()", analysis)
        self.assertIn("local scaleFactor = targetWidth / loopData[3]", apply_average)
        self.assertIn("local widthOffset = widthAxis * (dot delta widthAxis)", apply_average)
        self.assertIn("local fixedOffset = delta - widthOffset", apply_average)
        self.assertIn("loopData[2] + fixedOffset + (widthOffset * scaleFactor)", apply_average)
        self.assertNotIn("loopData[2] + ((currentP - loopData[2]) * scaleFactor)", apply_average)
        self.assertNotIn("readReference", handler)
        self.assertIn("analyzeSelectedWidthLoops", handler)

    def test_successful_vertex_write_is_not_reclassified_as_apply_failure(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")
        length_apply = maxscript_section(source, "fn applyReferenceLength", "fn otherEdgeVertex")
        width_apply = maxscript_section(source, "fn applyReferenceWidth", "on btnReadRef pressed")

        self.assertNotRegex(length_apply, r"(?m)^\s*maxError <= tolerance\s*$")
        self.assertNotRegex(width_apply, r"(?m)^\s*maxError <= tolerance\s*$")
        self.assertIn(
            "xxRibbonWidthNormalizerLastAnalysis = #(targetLength, candidates.count, maxError, validationPassed)",
            length_apply,
        )
        self.assertIn(
            "xxRibbonWidthNormalizerLastAnalysis = #(targetWidth, candidates.count, maxError, validationPassed)",
            width_apply,
        )
        self.assertIn("应用完成，但严格误差校验未通过", source)
        self.assertNotIn("模型没有得到可靠结果", source)

    def test_maxscript_delimiters_are_balanced(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")
        source = re.sub(r"/\*.*?\*/", "", source, flags=re.DOTALL)
        source = re.sub(r"--.*?$", "", source, flags=re.MULTILINE)
        source = re.sub(r'"(?:\\.|[^"\\])*"', '""', source)

        pairs = {')': '(', ']': '[', '}': '{'}
        stack: list[str] = []
        for char in source:
            if char in "([{":
                stack.append(char)
            elif char in pairs:
                self.assertTrue(stack, f"unexpected closing delimiter: {char}")
                self.assertEqual(stack.pop(), pairs[char])
        self.assertEqual(stack, [])


if __name__ == "__main__":
    unittest.main()
