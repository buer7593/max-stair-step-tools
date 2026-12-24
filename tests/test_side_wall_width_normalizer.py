from __future__ import annotations

import math
import re
import unittest
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SCRIPT_PATH = PROJECT_ROOT / "scripts" / "侧墙等宽校正工具.ms"
BATCH_SMOKE_PATH = PROJECT_ROOT / "tests" / "侧墙等宽校正工具_批处理加载检查.ms"


def angle_delta_degrees(a: float, b: float) -> float:
    delta = abs(a - b) % 360.0
    return min(delta, 360.0 - delta)


def trace_local_direction_chain(angles: list[float], tolerance: float) -> set[int]:
    visited = {0}
    queue = [0]
    while queue:
        current = queue.pop(0)
        for neighbor in (current - 1, current + 1):
            if 0 <= neighbor < len(angles) and neighbor not in visited:
                if angle_delta_degrees(angles[current], angles[neighbor]) <= tolerance:
                    visited.add(neighbor)
                    queue.append(neighbor)
    return visited


def rebuild_open_chain(directions: list[tuple[float, float]], target: float) -> list[tuple[float, float]]:
    points = [(0.0, 0.0)]
    for dx, dy in directions:
        length = math.hypot(dx, dy)
        ux, uy = dx / length, dy / length
        px, py = points[-1]
        points.append((px + ux * target, py + uy * target))
    return points


def normalize(vector: tuple[float, float]) -> tuple[float, float]:
    length = math.hypot(*vector)
    return vector[0] / length, vector[1] / length


def resize_edges_to_average_length(
    edges: list[
        tuple[
            tuple[float, float, float],
            tuple[float, float, float],
        ]
    ],
) -> tuple[
    float,
    list[
        tuple[
            tuple[float, float, float],
            tuple[float, float, float],
        ]
    ],
]:
    average = sum(math.dist(start, end) for start, end in edges) / len(edges)
    resized = []
    for start, end in edges:
        original_length = math.dist(start, end)
        direction = tuple((end[axis] - start[axis]) / original_length for axis in range(3))
        center = tuple((start[axis] + end[axis]) / 2.0 for axis in range(3))
        half = average / 2.0
        resized.append(
            (
                tuple(center[axis] - direction[axis] * half for axis in range(3)),
                tuple(center[axis] + direction[axis] * half for axis in range(3)),
            )
        )
    return average, resized


def connected_edge_components(edges: list[tuple[int, int]]) -> list[list[int]]:
    remaining = list(range(len(edges)))
    components: list[list[int]] = []
    while remaining:
        seed = remaining.pop(0)
        component = [seed]
        frontier = [seed]
        while frontier:
            current = frontier.pop(0)
            current_vertices = set(edges[current])
            neighbors = [
                index for index in remaining if current_vertices.intersection(edges[index])
            ]
            for index in neighbors:
                component.append(index)
                frontier.append(index)
                remaining.remove(index)
        components.append(component)
    return components


def scale_edge_components_to_average_span(
    vertices: dict[int, tuple[float, float, float]],
    edges: list[tuple[int, int]],
) -> tuple[float, list[list[int]], dict[int, tuple[float, float, float]]]:
    components = connected_edge_components(edges)
    component_data = []
    for component in components:
        vertex_ids = sorted({vertex for edge_index in component for vertex in edges[edge_index]})
        center = tuple(
            sum(vertices[vertex_id][axis] for vertex_id in vertex_ids) / len(vertex_ids)
            for axis in range(3)
        )
        best_axis = None
        best_span = 0.0
        for edge_index in component:
            first, second = edges[edge_index]
            vector = tuple(vertices[second][axis] - vertices[first][axis] for axis in range(3))
            length = math.sqrt(sum(value * value for value in vector))
            axis = tuple(value / length for value in vector)
            span = projection_span(vertices, vertex_ids, axis)
            if span > best_span:
                best_axis = axis
                best_span = span
        assert best_axis is not None
        component_data.append((vertex_ids, center, best_span, best_axis))

    average = sum(data[2] for data in component_data) / len(component_data)
    resized = dict(vertices)
    for vertex_ids, center, span, width_axis in component_data:
        scale = average / span
        for vertex_id in vertex_ids:
            delta = tuple(vertices[vertex_id][axis] - center[axis] for axis in range(3))
            width_distance = sum(delta[axis] * width_axis[axis] for axis in range(3))
            resized[vertex_id] = tuple(
                center[axis]
                + (delta[axis] - width_axis[axis] * width_distance)
                + width_axis[axis] * width_distance * scale
                for axis in range(3)
            )
    return average, components, resized


def projection_span(
    vertices: dict[int, tuple[float, float, float]],
    vertex_ids: list[int],
    axis: tuple[float, float, float],
) -> float:
    projections = [
        sum(vertices[vertex_id][dimension] * axis[dimension] for dimension in range(3))
        for vertex_id in vertex_ids
    ]
    return max(projections) - min(projections)


def left_normal(start: tuple[float, float], end: tuple[float, float]) -> tuple[float, float]:
    tangent = normalize((end[0] - start[0], end[1] - start[1]))
    return -tangent[1], tangent[0]


def offset_open_polyline(
    points: list[tuple[float, float]], width: float
) -> list[tuple[float, float]]:
    normals = [left_normal(points[index], points[index + 1]) for index in range(len(points) - 1)]
    offsets = [(normals[0][0] * width, normals[0][1] * width)]

    for index in range(1, len(points) - 1):
        previous = normals[index - 1]
        following = normals[index]
        miter = normalize((previous[0] + following[0], previous[1] + following[1]))
        scale = width / (miter[0] * following[0] + miter[1] * following[1])
        offsets.append((miter[0] * scale, miter[1] * scale))

    offsets.append((normals[-1][0] * width, normals[-1][1] * width))
    return [
        (point[0] + offset[0], point[1] + offset[1])
        for point, offset in zip(points, offsets, strict=True)
    ]


def segment_endpoint_widths(
    guide: list[tuple[float, float]], offset: list[tuple[float, float]]
) -> list[float]:
    widths: list[float] = []
    for index in range(len(guide) - 1):
        normal = left_normal(guide[index], guide[index + 1])
        for endpoint in (index, index + 1):
            delta = (
                offset[endpoint][0] - guide[endpoint][0],
                offset[endpoint][1] - guide[endpoint][1],
            )
            widths.append(abs(delta[0] * normal[0] + delta[1] * normal[1]))
    return widths


def maxscript_section(source: str, start: str, end: str) -> str:
    return source.split(start, 1)[1].split(end, 1)[0]


class SideWallWidthNormalizerTests(unittest.TestCase):
    def test_local_direction_tracking_reaches_entire_curved_strip(self) -> None:
        angles = [0.0, 10.0, 20.0, 30.0, 40.0, 50.0, 60.0]

        old_absolute_matches = {
            index for index, angle in enumerate(angles) if angle_delta_degrees(angles[0], angle) <= 12.0
        }
        new_local_matches = trace_local_direction_chain(angles, tolerance=12.0)

        self.assertEqual(old_absolute_matches, {0, 1})
        self.assertEqual(new_local_matches, set(range(len(angles))))

    def test_sequential_rebuild_makes_every_connected_edge_target_length(self) -> None:
        directions = [(3.0, 4.0), (0.0, 2.0), (-4.0, 3.0), (-1.0, 0.0)]
        target = 7.5
        points = rebuild_open_chain(directions, target)

        lengths = [
            math.dist(points[index], points[index + 1])
            for index in range(len(points) - 1)
        ]
        for length in lengths:
            self.assertAlmostEqual(length, target, places=9)

    def test_equal_connector_lengths_can_make_a_bend_visually_narrower(self) -> None:
        guide = [(0.0, 0.0), (5.0, 0.0), (8.0, 3.0), (12.0, 3.0)]
        target = 2.0
        true_offset = offset_open_polyline(guide, target)
        equal_length_connectors = []
        for anchor, moving in zip(guide, true_offset, strict=True):
            direction = normalize((moving[0] - anchor[0], moving[1] - anchor[1]))
            equal_length_connectors.append(
                (anchor[0] + direction[0] * target, anchor[1] + direction[1] * target)
            )

        widths = segment_endpoint_widths(guide, equal_length_connectors)
        self.assertLess(min(widths), target * 0.99)

    def test_mitered_offset_preserves_actual_width_on_every_segment(self) -> None:
        guide = [(0.0, 0.0), (5.0, 0.0), (8.0, 3.0), (12.0, 3.0)]
        target = 2.0
        offset = offset_open_polyline(guide, target)

        for width in segment_endpoint_widths(guide, offset):
            self.assertAlmostEqual(width, target, places=9)

        corner_connector = math.dist(guide[1], offset[1])
        self.assertGreater(corner_connector, target)

    def test_center_mode_offsets_both_sides_by_half_width(self) -> None:
        centerline = [(0.0, 0.0), (5.0, 0.0), (8.0, 3.0), (12.0, 3.0)]
        target = 2.0
        first_side = offset_open_polyline(centerline, -target / 2.0)
        second_side = offset_open_polyline(centerline, target / 2.0)

        for width in segment_endpoint_widths(first_side, second_side):
            self.assertAlmostEqual(width, target, places=9)

    def test_selected_disjoint_edges_keep_midpoints_and_directions_at_average_length(self) -> None:
        edges = [
            ((0.0, 0.0, 0.0), (2.0, 0.0, 0.0)),
            ((2.0, 1.0, 0.0), (2.0, 5.0, 0.0)),
            ((1.0, 1.0, 1.0), (4.0, 5.0, 1.0)),
        ]

        average, resized = resize_edges_to_average_length(edges)

        self.assertAlmostEqual(average, 11.0 / 3.0, places=9)
        for (original_start, original_end), (new_start, new_end) in zip(
            edges, resized, strict=True
        ):
            self.assertAlmostEqual(math.dist(new_start, new_end), average, places=9)
            for axis in range(3):
                original_center = (original_start[axis] + original_end[axis]) / 2.0
                new_center = (new_start[axis] + new_end[axis]) / 2.0
                self.assertAlmostEqual(new_center, original_center, places=9)

            original_length = math.dist(original_start, original_end)
            original_direction = tuple(
                (original_end[axis] - original_start[axis]) / original_length for axis in range(3)
            )
            new_direction = tuple(
                (new_end[axis] - new_start[axis]) / average for axis in range(3)
            )
            for axis in range(3):
                self.assertAlmostEqual(new_direction[axis], original_direction[axis], places=9)

    def test_connected_edges_form_separate_loops_and_keep_each_loop_shape(self) -> None:
        vertices = {
            1: (0.0, 0.0, 0.0),
            2: (1.0, 1.0, 0.0),
            3: (2.0, 0.0, 0.0),
            4: (8.0, 0.0, 1.0),
            5: (10.0, 2.0, 1.0),
            6: (12.0, 0.0, 1.0),
            7: (20.0, -1.5, 2.0),
            8: (20.0, 1.5, 2.0),
        }
        edges = [(1, 2), (2, 3), (4, 5), (5, 6), (7, 8)]

        average, components, resized = scale_edge_components_to_average_span(vertices, edges)

        self.assertEqual(components, [[0, 1], [2, 3], [4]])
        self.assertAlmostEqual(average, 1.0 + math.sqrt(2.0), places=9)
        expected_axes = [
            (math.sqrt(0.5), math.sqrt(0.5), 0.0),
            (math.sqrt(0.5), math.sqrt(0.5), 0.0),
            (0.0, 1.0, 0.0),
        ]
        for component, width_axis in zip(components, expected_axes, strict=True):
            vertex_ids = sorted(
                {vertex for edge_index in component for vertex in edges[edge_index]}
            )
            original_center = tuple(
                sum(vertices[vertex_id][axis] for vertex_id in vertex_ids) / len(vertex_ids)
                for axis in range(3)
            )
            new_center = tuple(
                sum(resized[vertex_id][axis] for vertex_id in vertex_ids) / len(vertex_ids)
                for axis in range(3)
            )
            self.assertAlmostEqual(projection_span(resized, vertex_ids, width_axis), average, places=9)
            for axis in range(3):
                self.assertAlmostEqual(new_center[axis], original_center[axis], places=9)

    def test_loop_width_alignment_preserves_thickness_and_uses_each_local_axis(self) -> None:
        diagonal = math.sqrt(0.5)
        vertices = {
            1: (-1.0, 0.0, -0.5),
            2: (1.0, 0.0, -0.5),
            3: (1.0, 0.0, 0.5),
            4: (-1.0, 0.0, 0.5),
            5: (10.0 - 2.0 * diagonal, -2.0 * diagonal, -0.5),
            6: (10.0 + 2.0 * diagonal, 2.0 * diagonal, -0.5),
            7: (10.0 + 2.0 * diagonal, 2.0 * diagonal, 0.5),
            8: (10.0 - 2.0 * diagonal, -2.0 * diagonal, 0.5),
        }
        edges = [
            (1, 2), (2, 3), (3, 4), (4, 1),
            (5, 6), (6, 7), (7, 8), (8, 5),
        ]

        average, components, resized = scale_edge_components_to_average_span(vertices, edges)

        self.assertEqual([set(component) for component in components], [{0, 1, 2, 3}, {4, 5, 6, 7}])
        self.assertAlmostEqual(average, 3.0, places=9)
        first_ids = [1, 2, 3, 4]
        second_ids = [5, 6, 7, 8]
        self.assertAlmostEqual(projection_span(resized, first_ids, (1.0, 0.0, 0.0)), 3.0, places=9)
        self.assertAlmostEqual(
            projection_span(resized, second_ids, (diagonal, diagonal, 0.0)),
            3.0,
            places=9,
        )
        self.assertAlmostEqual(projection_span(resized, first_ids, (0.0, 0.0, 1.0)), 1.0, places=9)
        self.assertAlmostEqual(projection_span(resized, second_ids, (0.0, 0.0, 1.0)), 1.0, places=9)

    def test_maxscript_keeps_length_mode_and_adds_width_compensation(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")

        self.assertIn('labels:#("统一线段长度", "实际宽度补偿")', source)
        self.assertIn("default:1", source)
        self.assertIn("applyReferenceLength", source)
        self.assertIn("applyReferenceWidth", source)
        self.assertIn("miterOffset", source)
        self.assertIn("maxActualWidthError", source)
        self.assertIn('checkbox chkBackup "应用前保留备份复制件（可选）"', source)
        self.assertIn("checked:false", source)
        self.assertIn('button btnApply "直接应用到当前模型"', source)
        self.assertIn('undo "侧墙等宽校正（当前模型）" on', source)
        self.assertIn("maxCandidateLengthError", source)
        self.assertNotIn("copy componentEdgeIds", source)
        self.assertNotIn("copy unvisited", source)
        self.assertNotIn("chkTestCopy", source)
        self.assertNotIn("只生成测试复制件", source)

    def test_tool_uses_new_public_name_and_entrypoint(self) -> None:
        source = SCRIPT_PATH.read_text(encoding="utf-8")
        batch_smoke = BATCH_SMOKE_PATH.read_text(encoding="utf-8")

        self.assertTrue(SCRIPT_PATH.is_file())
        self.assertTrue(BATCH_SMOKE_PATH.is_file())
        self.assertFalse((PROJECT_ROOT / "scripts" / "侧墙参考边统一工具.ms").exists())
        self.assertFalse((PROJECT_ROOT / "tests" / "侧墙参考边统一工具_批处理加载检查.ms").exists())
        self.assertIn('rollout xxSideWallEqualWidthCorrectorRollout "侧墙等宽校正"', source)
        self.assertIn('undo "侧墙等宽校正（当前模型）" on', source)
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
