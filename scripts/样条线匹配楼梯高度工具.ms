/*
  Max 样条线匹配楼梯高度工具 - 中文版
  用途：把楼梯下方的弧形条、侧边模型、扶手底件等，按已完成楼梯片的高度趋势自动贴上去。

  推荐流程：
  1. 选中已经逐级抬高的楼梯片，点击“记录楼梯高度样本”。
  2. 选中需要贴到楼梯上的模型，点击“匹配当前选择顶点高度”。
  3. “拾取圆心物体/轴心”可以拾取任意物体，脚本会用该物体轴心作为圆心。
  4. 如果方向或高度不理想，调整“高度偏移”“平滑次数”“采样高度来源”后重试。
*/

try (destroyDialog ::xxStairHeightMatcherRollout) catch()

global xxStairHeightMatcherSamples = #()
global xxStairHeightMatcherNearestSamples = #()
global xxStairHeightMatcherLastState = #()

rollout xxStairHeightMatcherRollout "样条线匹配楼梯高度工具" width:420 height:540
(
    local pickedCenter = undefined
    local sampleCenter = undefined

    groupBox grpCenter "圆心 / 排序中心" pos:[10,10] width:400 height:80
    pickButton btnPickCenter "拾取圆心物体/轴心" pos:[25,35] width:145 height:28 autoDisplay:true
    label lblCenter "圆心：拾取物体轴心 / StairCenter / 样本平均中心" pos:[180,42] width:215 height:18

    groupBox grpSample "第一步：记录楼梯高度样本" pos:[10,100] width:400 height:115
    radioButtons rdoSampleZ "采样高度来源：" labels:#("物体轴心 Z", "包围盒顶部 Z", "包围盒底部 Z") columns:1 pos:[25,125] default:2
    button btnRecord "记录当前选择为楼梯样本" pos:[225,125] width:160 height:32
    label lblSample "样本：未记录" pos:[25,188] width:330 height:18

    groupBox grpApply "第二步：匹配目标模型" pos:[10,225] width:400 height:220
    radioButtons rdoMatchMode "匹配模式：" labels:#("按最近踏步顶部/边缘匹配", "按角度坡度匹配") columns:1 pos:[25,250] default:1
    spinner spnOffset "高度偏移：" pos:[25,305] width:205 range:[-100000,100000,0.0] type:#worldUnits fieldwidth:80
    spinner spnSmoothing "平滑次数：" pos:[25,335] width:205 range:[0,20,0] type:#integer fieldwidth:80
    checkbox chkConvert "非 Editable Poly/Mesh/样条线 自动转可编辑对象" pos:[25,368] checked:true
    checkbox chkClamp "角度模式：超出范围钳制到首尾高度" pos:[25,393] checked:true
    button btnApply "匹配当前选择顶点高度" pos:[25,418] width:360 height:24

    button btnRestore "恢复上一次匹配" pos:[25,460] width:360 height:26
    label lblInfo "提示：目标模型会直接改顶点/结点 Z，执行前建议保存或保留备份。" pos:[25,500] width:360 height:18

    fn nodeIsValid n =
    (
        try (isValidNode n) catch (false)
    )

    fn pairCompare a b =
    (
        if a[1] < b[1] then -1 else if a[1] > b[1] then 1 else 0
    )

    fn getObjectCenter obj =
    (
        local bb = try (nodeGetBoundingBox obj (matrix3 1)) catch (undefined)
        if bb == undefined then obj.pos else ((bb[1] + bb[2]) / 2.0)
    )

    fn getAverageCenter objs =
    (
        local c = [0,0,0]
        for obj in objs do c += getObjectCenter obj
        c / objs.count
    )

    fn getCenterPos objs =
    (
        if nodeIsValid pickedCenter then
        (
            lblCenter.text = "圆心轴心：" + pickedCenter.name
            pickedCenter.pos
        )
        else
        (
            local namedCenter = getNodeByName "StairCenter"
            if nodeIsValid namedCenter then
            (
                lblCenter.text = "圆心：StairCenter"
                namedCenter.pos
            )
            else
            (
                lblCenter.text = "圆心：样本平均中心"
                getAverageCenter objs
            )
        )
    )

    fn getBBoxZ obj mode =
    (
        local bb = try (nodeGetBoundingBox obj (matrix3 1)) catch (undefined)
        if bb == undefined then obj.pos.z
        else if mode == 2 then bb[2].z
        else if mode == 3 then bb[1].z
        else obj.pos.z
    )

    fn getBBoxTopPoints obj =
    (
        local points = #()
        local bb = try (nodeGetBoundingBox obj (matrix3 1)) catch (undefined)
        if bb != undefined do
        (
            local minP = bb[1]
            local maxP = bb[2]
            local topZ = maxP.z
            append points [minP.x, minP.y, topZ]
            append points [minP.x, maxP.y, topZ]
            append points [maxP.x, minP.y, topZ]
            append points [maxP.x, maxP.y, topZ]
            append points [((minP.x + maxP.x) / 2.0), ((minP.y + maxP.y) / 2.0), topZ]
        )
        points
    )

    fn collectTopWorldPoints obj topZ =
    (
        local points = #()
        local bb = try (nodeGetBoundingBox obj (matrix3 1)) catch (undefined)
        if bb == undefined then points
        else
        (
            local height = abs (bb[2].z - bb[1].z)
            local tolerance = amax 0.5 (height * 0.2)
            local tm = obj.transform

            if classOf obj == Editable_Poly then
            (
                local n = polyop.getNumVerts obj
                for i = 1 to n do
                (
                    local p = (polyop.getVert obj i) * tm
                    if abs (p.z - topZ) <= tolerance do append points p
                )
            )
            else if classOf obj == Editable_mesh then
            (
                local n = getNumVerts obj.mesh
                for i = 1 to n do
                (
                    local p = (getVert obj.mesh i) * tm
                    if abs (p.z - topZ) <= tolerance do append points p
                )
            )

            if points.count == 0 do points = getBBoxTopPoints obj
            points
        )
    )

    fn xyDistance a b =
    (
        local dx = a.x - b.x
        local dy = a.y - b.y
        sqrt ((dx * dx) + (dy * dy))
    )

    fn unwrapAngles sortedPairs =
    (
        if sortedPairs.count <= 1 then sortedPairs
        else
        (
            local result = #()
            local largestGap = -1.0
            local largestGapIndex = 1

            for i = 1 to sortedPairs.count do
            (
                local currentA = sortedPairs[i][1]
                local nextA = if i == sortedPairs.count then (sortedPairs[1][1] + 360.0) else sortedPairs[i + 1][1]
                local gap = nextA - currentA
                if gap > largestGap do
                (
                    largestGap = gap
                    largestGapIndex = i
                )
            )

            local startIndex = largestGapIndex + 1
            if startIndex > sortedPairs.count do startIndex = 1

            local prev = undefined
            for step = 0 to (sortedPairs.count - 1) do
            (
                local idx = startIndex + step
                while idx > sortedPairs.count do idx -= sortedPairs.count

                local a = sortedPairs[idx][1]
                if prev != undefined do
                (
                    while a <= prev do a += 360.0
                )

                append result #(a, sortedPairs[idx][2])
                prev = a
            )
            result
        )
    )

    fn buildSamples objs =
    (
        sampleCenter = getCenterPos objs
        local pairs = #()
        local nearestSamples = #()

        for obj in objs do
        (
            local p = getObjectCenter obj
            local ang = atan2 (p.y - sampleCenter.y) (p.x - sampleCenter.x)
            local z = getBBoxZ obj rdoSampleZ.state
            append pairs #(ang, z)

            local bb = try (nodeGetBoundingBox obj (matrix3 1)) catch (undefined)
            local topZ = if bb == undefined then z else bb[2].z
            local topPoints = collectTopWorldPoints obj topZ
            append nearestSamples #(obj.name, p, topZ, topPoints)
        )

        qsort pairs pairCompare
        xxStairHeightMatcherSamples = unwrapAngles pairs
        xxStairHeightMatcherNearestSamples = nearestSamples
    )

    fn normalizeAngleForSamples a =
    (
        if xxStairHeightMatcherSamples.count == 0 then a
        else
        (
            local firstA = xxStairHeightMatcherSamples[1][1]
            local lastA = xxStairHeightMatcherSamples[xxStairHeightMatcherSamples.count][1]
            local candidates = #(a, a + 360.0, a - 360.0, a + 720.0, a - 720.0)
            local result = candidates[1]
            local bestDist = 1e9

            for c in candidates do
            (
                local dist = 0.0
                if c < firstA then dist = firstA - c
                else if c > lastA then dist = c - lastA
                else dist = 0.0

                if dist < bestDist do
                (
                    bestDist = dist
                    result = c
                )
            )

            if chkClamp.checked then
            (
                if result < firstA do result = firstA
                if result > lastA do result = lastA
            )
            result
        )
    )

    fn sampleZByAngle rawAngle =
    (
        local samples = xxStairHeightMatcherSamples
        if samples.count == 0 then 0.0
        else if samples.count == 1 then samples[1][2]
        else
        (
            local a = normalizeAngleForSamples rawAngle
            local firstA = samples[1][1]
            local lastA = samples[samples.count][1]

            if a <= firstA then samples[1][2]
            else if a >= lastA then samples[samples.count][2]
            else
            (
                local z = samples[1][2]
                for i = 1 to (samples.count - 1) while a >= samples[i][1] do
                (
                    if a <= samples[i + 1][1] then
                    (
                        local t = (a - samples[i][1]) / (samples[i + 1][1] - samples[i][1])
                        z = samples[i][2] + ((samples[i + 1][2] - samples[i][2]) * t)
                        exit
                    )
                )
                z
            )
        )
    )

    fn sampleZByNearestStair worldPoint =
    (
        local samples = xxStairHeightMatcherNearestSamples
        if samples.count == 0 then sampleZByAngle (atan2 (worldPoint.y - sampleCenter.y) (worldPoint.x - sampleCenter.x))
        else
        (
            local bestZ = samples[1][3]
            local bestDistance = 1e9

            for sample in samples do
            (
                local topZ = sample[3]
                local topPoints = sample[4]

                if topPoints.count == 0 then
                (
                    local d = xyDistance worldPoint sample[2]
                    if d < bestDistance do
                    (
                        bestDistance = d
                        bestZ = topZ
                    )
                )
                else
                (
                    for p in topPoints do
                    (
                        local d = xyDistance worldPoint p
                        if d < bestDistance do
                        (
                            bestDistance = d
                            bestZ = topZ
                        )
                    )
                )
            )

            bestZ
        )
    )

    fn sampleZForPoint worldPoint =
    (
        if rdoMatchMode.state == 1 then sampleZByNearestStair worldPoint
        else
        (
            local ang = atan2 (worldPoint.y - sampleCenter.y) (worldPoint.x - sampleCenter.x)
            sampleZByAngle ang
        )
    )

    fn canEditAsPoly obj =
    (
        try ((classOf obj == Editable_Poly) or (superClassOf obj == GeometryClass)) catch (false)
    )

    fn canEditAsShape obj =
    (
        try (superClassOf obj == shape) catch (false)
    )

    fn collectVertPositions obj =
    (
        local data = #()
        if classOf obj == Editable_Poly then
        (
            local n = polyop.getNumVerts obj
            for i = 1 to n do append data #(i, polyop.getVert obj i)
        )
        else if classOf obj == Editable_mesh then
        (
            local n = getNumVerts obj.mesh
            for i = 1 to n do append data #(i, getVert obj.mesh i)
        )
        data
    )

    fn collectShapeKnotPositions obj =
    (
        local data = #()
        local splineCount = numSplines obj
        for s = 1 to splineCount do
        (
            local knotCount = numKnots obj s
            for k = 1 to knotCount do
            (
                append data #(s, k, getKnotPoint obj s k, getInVec obj s k, getOutVec obj s k)
            )
        )
        data
    )

    fn setVertLocal obj vertIndex localPos =
    (
        if classOf obj == Editable_Poly then polyop.setVert obj vertIndex localPos
        else if classOf obj == Editable_mesh then setVert obj.mesh vertIndex localPos
    )

    fn setShapeKnotWorld obj item newPoint =
    (
        local s = item[1]
        local k = item[2]
        local oldPoint = item[3]
        local oldIn = item[4]
        local oldOut = item[5]
        local delta = newPoint - oldPoint

        setKnotPoint obj s k newPoint
        setInVec obj s k (oldIn + delta)
        setOutVec obj s k (oldOut + delta)
    )

    fn restoreObjectState nodeData =
    (
        local obj = nodeData[1]
        local stateType = nodeData[2]
        local data = nodeData[3]

        if nodeIsValid obj do
        (
            if stateType == #shape then
            (
                for item in data do
                (
                    setKnotPoint obj item[1] item[2] item[3]
                    setInVec obj item[1] item[2] item[4]
                    setOutVec obj item[1] item[2] item[5]
                )
                updateShape obj
            )
            else
            (
                for item in data do setVertLocal obj item[1] item[2]
                try (update obj) catch()
            )
        )
    )

    fn smoothLocalZ obj vertData passes =
    (
        if passes <= 0 then vertData
        else
        (
            local smoothed = copy vertData
            for p = 1 to passes do
            (
                if smoothed.count > 2 then
                (
                    local next = copy smoothed
                    for i = 2 to (smoothed.count - 1) do
                    (
                        local avg = (smoothed[i - 1][2].z + smoothed[i][2].z + smoothed[i + 1][2].z) / 3.0
                        next[i][2].z = avg
                    )
                    smoothed = next
                )
            )
            smoothed
        )
    )

    fn matchOneObject obj =
    (
        if canEditAsShape obj then
        (
            if (classOf obj != SplineShape and chkConvert.checked) then convertToSplineShape obj

            if not canEditAsShape obj then
            (
                format "跳过：% 不是可编辑样条线。\n" obj.name
                false
            )
            else
            (
                local original = collectShapeKnotPositions obj
                if original.count == 0 then
                (
                    format "跳过：% 没有可处理的样条线结点。\n" obj.name
                    false
                )
                else
                (
                    append xxStairHeightMatcherLastState #(obj, #shape, original)

                    local edited = #()
                    for item in original do
                    (
                        local worldP = item[3]
                        worldP.z = (sampleZForPoint worldP) + spnOffset.value
                        append edited #(item[1], item[2], worldP, item[4], item[5], item[3])
                    )

                    if spnSmoothing.value > 0 and edited.count > 2 then
                    (
                        for p = 1 to spnSmoothing.value do
                        (
                            local next = copy edited
                            for i = 2 to (edited.count - 1) do
                            (
                                local avg = (edited[i - 1][3].z + edited[i][3].z + edited[i + 1][3].z) / 3.0
                                next[i][3].z = avg
                            )
                            edited = next
                        )
                    )

                    for i = 1 to edited.count do
                    (
                        local originalItem = #(edited[i][1], edited[i][2], edited[i][6], edited[i][4], edited[i][5])
                        setShapeKnotWorld obj originalItem edited[i][3]
                    )

                    updateShape obj
                    true
                )
            )
        )
        else
        (
            if (classOf obj != Editable_Poly and classOf obj != Editable_mesh and chkConvert.checked and canEditAsPoly obj) then convertToPoly obj

            if (classOf obj != Editable_Poly and classOf obj != Editable_mesh) then
            (
                format "跳过：% 不是可编辑网格/多边形/样条线。\n" obj.name
                false
            )
            else
            (
                local original = collectVertPositions obj
                append xxStairHeightMatcherLastState #(obj, #mesh, original)

                local tm = obj.transform
                local invTm = inverse tm
                local edited = #()

                for item in original do
                (
                    local idx = item[1]
                    local localP = item[2]
                    local worldP = localP * tm
                    worldP.z = (sampleZForPoint worldP) + spnOffset.value
                    local newLocalP = worldP * invTm
                    append edited #(idx, newLocalP)
                )

                edited = smoothLocalZ obj edited spnSmoothing.value

                for item in edited do setVertLocal obj item[1] item[2]
                try (update obj) catch()
                true
            )
        )
    )

    on btnPickCenter picked obj do
    (
        pickedCenter = obj
        if nodeIsValid pickedCenter then lblCenter.text = "圆心轴心：" + pickedCenter.name
    )

    on btnRecord pressed do
    (
        local objs = selection as array
        if objs.count < 2 then
        (
            messageBox "请先选择已经抬高好的楼梯片，至少两个。" title:"样条线匹配楼梯高度工具"
        )
        else
        (
            buildSamples objs
            lblSample.text = "样本：" + (objs.count as string) + " 个楼梯片"
            format "楼梯高度样本已记录：% 个。\n" objs.count
        )
    )

    on btnApply pressed do
    (
        if xxStairHeightMatcherSamples.count < 2 then
        (
            messageBox "请先记录楼梯高度样本。" title:"样条线匹配楼梯高度工具"
        )
        else
        (
            local targets = selection as array
            if targets.count < 1 then
            (
                messageBox "请先选择要匹配到楼梯上的模型。" title:"样条线匹配楼梯高度工具"
            )
            else
            (
                xxStairHeightMatcherLastState = #()
                local doneCount = 0

                undo "楼梯高度匹配" on
                (
                    for obj in targets do
                    (
                        if matchOneObject obj do doneCount += 1
                    )
                )

                messageBox ("已处理 " + (doneCount as string) + " 个模型。") title:"样条线匹配楼梯高度工具"
            )
        )
    )

    on btnRestore pressed do
    (
        if xxStairHeightMatcherLastState.count == 0 then
        (
            messageBox "当前会话还没有可恢复的上一次匹配结果。" title:"样条线匹配楼梯高度工具"
        )
        else
        (
            undo "恢复楼梯高度匹配" on
            (
                for nodeData in xxStairHeightMatcherLastState do restoreObjectState nodeData
            )
        )
    )
)

createDialog xxStairHeightMatcherRollout
