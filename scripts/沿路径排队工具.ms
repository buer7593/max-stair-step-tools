/*
  Max 沿路径排队工具
  用法：
  1. 运行脚本后拾取一条样条线作为路径。
  2. 选择一个源物体，点击“读取当前选择为源物体”。
  3. 按数量或间距沿路径生成测试复制件，确认后再取消测试复制件生成正式结果。
*/

try (destroyDialog ::xxPathQueueToolRollout) catch()

global xxPathQueueToolLastState = #()

rollout xxPathQueueToolRollout "沿路径排队工具" width:430 height:730
(
    local pickedPath = undefined
    local sourceObj = undefined
    local pickedAnchor = undefined
    local lastBuildPathMatrixError = ""

    groupBox grpPath "第一步：路径和源物体" pos:[10,10] width:410 height:115
    pickButton btnPickPath "拾取路径样条" pos:[25,35] width:175 height:28 autoDisplay:true
    button btnReadSource "读取当前选择为源物体" pos:[215,35] width:175 height:28
    label lblPath "路径：未拾取" pos:[25,72] width:370 height:18
    label lblSource "源物体：未读取" pos:[25,95] width:370 height:18

    groupBox grpMode "第二步：排列方式" pos:[10,135] width:410 height:105
    radioButtons rdoMode "排列模式：" labels:#("复制一个源物体排队", "重排当前多个物体") columns:1 pos:[25,158] default:1
    radioButtons rdoDistribution "分布方式：" labels:#("按数量均分", "按间距排布") columns:2 pos:[25,208] default:1

    groupBox grpParams "第三步：路径参数" pos:[10,250] width:410 height:195
    spinner spnCount "数量：" pos:[25,275] width:160 range:[1,10000,24] type:#integer fieldwidth:65
    spinner spnSpacing "间距：" pos:[220,275] width:160 range:[0.001,1000000,100.0] type:#worldUnits fieldwidth:75
    spinner spnStart "起始百分比：" pos:[25,305] width:160 range:[0,100,0] type:#float fieldwidth:65
    spinner spnEnd "结束百分比：" pos:[220,305] width:160 range:[0,100,100] type:#float fieldwidth:65
    spinner spnSideOffset "路径偏移：" pos:[25,335] width:160 range:[-1000000,1000000,0] type:#worldUnits fieldwidth:65
    spinner spnZOffset "垂直偏移：" pos:[220,335] width:160 range:[-1000000,1000000,0] type:#worldUnits fieldwidth:65
    spinner spnForwardOffset "沿切线偏移：" pos:[25,365] width:160 range:[-1000000,1000000,0] type:#worldUnits fieldwidth:65
    checkbox chkIncludeEnd "按间距排布时补一个末端点" pos:[220,367] checked:true
    radioButtons rdoHeightMode "高度来源：" labels:#("使用路径相对高度", "只用路径 XY，保持源高度", "使用路径 XYZ") columns:1 pos:[25,392] default:1
    spinner spnHeightScale "高度比例：" pos:[220,392] width:160 range:[-1000,1000,1.0] type:#float fieldwidth:65
    label lblHeightBase "高度基准：起始百分比处路径 Z" pos:[220,417] width:175 height:18

    groupBox grpAnchor "第四步：对齐锚点" pos:[10,455] width:410 height:95
    radioButtons rdoAnchor "对齐方式：" labels:#("轴心对齐路径", "包围盒中心估算", "包围盒内侧边估算", "包围盒外侧边估算", "拾取锚点物体对齐路径") columns:1 pos:[25,475] default:5
    pickButton btnPickAnchor "读取贴线锚点" pos:[220,483] width:170 height:26 autoDisplay:true
    label lblAnchor "锚点：未读取；精确贴线必须先读 Point/Dummy" pos:[220,515] width:175 height:30

    groupBox grpOrient "第五步：朝向控制" pos:[10,560] width:410 height:110
    radioButtons rdoForwardAxis "哪根本地轴朝向路径前进：" labels:#("X", "Y", "Z", "-X", "-Y", "-Z") columns:6 pos:[25,583] default:2
    radioButtons rdoUpAxis "哪根本地轴朝上：" labels:#("自动", "X", "Y", "Z", "-X", "-Y", "-Z") columns:7 pos:[25,617] default:1
    label lblUp "自动会读取源物体当前最接近世界 Z 的本地轴" pos:[25,647] width:360 height:18

    checkbox chkTestCopy "只生成测试复制件" pos:[25,675] checked:true
    button btnApply "应用到当前选择" pos:[220,671] width:175 height:30
    button btnRestore "恢复上一次应用" pos:[25,705] width:370 height:24

    fn nodeIsValid n =
    (
        try (isValidNode n) catch (false)
    )

    fn isShapeNode n =
    (
        nodeIsValid n and ((superClassOf n) == shape)
    )

    fn getPathLength shp =
    (
        local total = 0.0
        try
        (
            for s = 1 to (numSplines shp) do total += curveLength shp s
        )
        catch (total = 0.0)
        total
    )

    fn getPathPointWorld shp pct =
    (
        local p = [0,0,0]
        try
        (
            local t = pct / 100.0
            if t < 0.0 then t = 0.0
            if t > 1.0 then t = 1.0
            p = (interpCurve3D shp 1 t pathParam:true) * shp.transform
        )
        catch (p = undefined)
        p
    )

    fn getPathTangentWorld shp pct =
    (
        local delta = 0.05
        local p1Pct = pct - delta
        local p2Pct = pct + delta
        if p1Pct < 0.0 then p1Pct = pct
        if p2Pct > 100.0 then p2Pct = pct
        if p1Pct == p2Pct do
        (
            p1Pct = amax 0.0 (pct - 0.1)
            p2Pct = amin 100.0 (pct + 0.1)
        )

        local p1 = getPathPointWorld shp p1Pct
        local p2 = getPathPointWorld shp p2Pct
        if p1 == undefined or p2 == undefined then undefined
        else
        (
            local v = p2 - p1
            if (length v) < 0.0001 then undefined else normalize v
        )
    )

    fn flattenPointToHeight p heightValue =
    (
        [p.x, p.y, heightValue]
    )

    fn pointWithRelativeHeight p basePathZ sourceZ heightScale =
    (
        [p.x, p.y, sourceZ + ((p.z - basePathZ) * heightScale)]
    )

    fn flattenTangentXY tangent =
    (
        local v = [tangent.x, tangent.y, 0]
        if (length v) < 0.0001 then undefined else normalize v
    )

    fn getAxisLengths obj =
    (
        #(length obj.transform.row1, length obj.transform.row2, length obj.transform.row3)
    )

    fn getLocalBBox obj =
    (
        try (nodeGetBoundingBox obj obj.transform) catch (undefined)
    )

    fn getForwardAxisIndex axisState =
    (
        case axisState of
        (
            1: 1
            2: 2
            3: 3
            4: 1
            5: 2
            6: 3
            default: 2
        )
    )

    fn getSideAxisIndex axisState =
    (
        local forwardIdx = getForwardAxisIndex axisState
        case forwardIdx of
        (
            1: 2
            2: 1
            3: 1
            default: 1
        )
    )

    fn setPointCoord p idx v =
    (
        case idx of
        (
            1: p.x = v
            2: p.y = v
            3: p.z = v
        )
        p
    )

    fn getPointCoord p idx =
    (
        case idx of
        (
            1: p.x
            2: p.y
            3: p.z
            default: p.x
        )
    )

    fn getAnchorLocal obj anchorMode axisState =
    (
        if anchorMode == 1 then [0,0,0]
        else if anchorMode == 5 then
        (
            if nodeIsValid pickedAnchor then
                pickedAnchor.pos * (inverse obj.transform)
            else
                [0,0,0]
        )
        else
        (
            local bb = getLocalBBox obj
            if bb == undefined then [0,0,0]
            else
            (
                local anchor = (bb[1] + bb[2]) / 2.0
                if anchorMode == 3 or anchorMode == 4 do
                (
                    local sideIdx = getSideAxisIndex axisState
                    local sideValue = if anchorMode == 3 then (getPointCoord bb[1] sideIdx) else (getPointCoord bb[2] sideIdx)
                    anchor = setPointCoord anchor sideIdx sideValue
                )
                anchor
            )
        )
    )

    fn removePathDeformFromCopy obj =
    (
        for i = obj.modifiers.count to 1 by -1 do
        (
            local m = obj.modifiers[i]
            local cls = (classOf m) as string
            if (matchPattern cls pattern:"*Path*Deform*" ignoreCase:true) or (matchPattern cls pattern:"*SpacePathDeform*" ignoreCase:true) do
            (
                try (deleteModifier obj i) catch()
            )
        )
    )

    fn needsPickedAnchor =
    (
        rdoAnchor.state == 5
    )

    fn hasPickedAnchor =
    (
        nodeIsValid pickedAnchor
    )

    fn getForwardAxisIndexFromState axisState =
    (
        if axisState <= 3 then axisState else axisState - 3
    )

    fn getForwardAxisSignFromState axisState =
    (
        if axisState <= 3 then 1.0 else -1.0
    )

    fn getUpAxisIndexFromState upState =
    (
        case upState of
        (
            2: 1
            3: 2
            4: 3
            5: 1
            6: 2
            7: 3
            default: 3
        )
    )

    fn getUpAxisSignFromState upState =
    (
        if upState >= 5 then -1.0 else 1.0
    )

    fn detectAutoUpAxisState obj =
    (
        local worldUp = [0,0,1]
        local rows = #(obj.transform.row1, obj.transform.row2, obj.transform.row3)
        local bestIdx = 3
        local bestDot = -1.0
        local bestSignedDot = 1.0

        for i = 1 to 3 do
        (
            local rowDir = if (length rows[i]) < 0.0001 then [0,0,0] else normalize rows[i]
            local d = dot rowDir worldUp
            if (abs d) > bestDot do
            (
                bestDot = abs d
                bestSignedDot = d
                bestIdx = i
            )
        )

        if bestSignedDot >= 0 then bestIdx + 1 else bestIdx + 4
    )

    fn resolveUpAxisState obj upState =
    (
        if upState == 1 then detectAutoUpAxisState obj else upState
    )

    fn getOrientationConflictMessage obj forwardState upState =
    (
        local resolvedUp = resolveUpAxisState obj upState
        local forwardIdx = getForwardAxisIndexFromState forwardState
        local upIdx = getUpAxisIndexFromState resolvedUp
        if forwardIdx == upIdx then
            ("前进轴和上轴不能使用同一根本地轴。当前前进轴状态：" + (forwardState as string) + "，上轴状态：" + (resolvedUp as string))
        else
            ""
    )

    fn buildPathMatrix point tangent sideOffset forwardOffset zOffset forwardState upState sourceNode axisLengths anchorLocal =
    (
        lastBuildPathMatrixError = ""
        local worldUp = [0,0,1]
        local forward = normalize tangent
        local desiredUp = worldUp - (forward * (dot worldUp forward))

        if (length desiredUp) < 0.0001 then
        (
            lastBuildPathMatrixError = "路径方向接近世界 Z，无法稳定锁定上轴。"
            undefined
        )
        else
        (
            desiredUp = normalize desiredUp
            local side = normalize (cross forward desiredUp)
            side = normalize side
            local targetPos = point + (side * sideOffset) + (forward * forwardOffset) + (worldUp * zOffset)

            local resolvedUpState = resolveUpAxisState sourceNode upState
            local forwardIdx = getForwardAxisIndexFromState forwardState
            local forwardSign = getForwardAxisSignFromState forwardState
            local upIdx = getUpAxisIndexFromState resolvedUpState
            local upSign = getUpAxisSignFromState resolvedUpState

            if forwardIdx == upIdx then
            (
                lastBuildPathMatrixError = "前进轴和上轴不能使用同一根本地轴。"
                undefined
            )
            else
            (
                local axes = #([0,0,0], [0,0,0], [0,0,0])
                axes[forwardIdx] = forward * forwardSign
                axes[upIdx] = desiredUp * upSign

                local missingIdx = 6 - forwardIdx - upIdx
                case missingIdx of
                (
                    1: axes[1] = normalize (cross axes[2] axes[3])
                    2: axes[2] = normalize (cross axes[3] axes[1])
                    3: axes[3] = normalize (cross axes[1] axes[2])
                )

                local xAxis = normalize axes[1]
                local yAxis = normalize axes[2]
                local zAxis = normalize axes[3]

                local tm = matrix3 (xAxis * axisLengths[1]) (yAxis * axisLengths[2]) (zAxis * axisLengths[3]) targetPos
                local anchorWorld = anchorLocal * tm
                tm.pos += (targetPos - anchorWorld)
                tm
            )
        )
    )

    fn collectPercentSamples shp distribution count spacing startPct endPct includeEnd =
    (
        local samples = #()
        local a = startPct
        local b = endPct
        local forwardRange = b >= a
        local rangePct = abs (b - a)
        local pathLen = getPathLength shp
        local rangeLen = pathLen * (rangePct / 100.0)

        if rangePct <= 0.0001 or pathLen <= 0.0001 then samples
        else if distribution == 1 then
        (
            local c = amax 1 count
            if c == 1 then append samples a
            else
            (
                for i = 1 to c do
                (
                    local u = (i - 1) as float / (c - 1)
                    append samples (a + ((b - a) * u))
                )
            )
        )
        else
        (
            local stepPct = (spacing / pathLen) * 100.0
            if stepPct <= 0.000001 then samples
            else
            (
                local signedStep = if forwardRange then stepPct else -stepPct
                local p = a
                local guard = 0
                while guard < 10000 and ((forwardRange and p <= b) or ((not forwardRange) and p >= b)) do
                (
                    append samples p
                    p += signedStep
                    guard += 1
                )
                if includeEnd and samples.count > 0 do
                (
                    if (abs (samples[samples.count] - b)) > 0.001 do append samples b
                )
            )
        )
        samples
    )

    fn rememberCreated obj =
    (
        append xxPathQueueToolLastState #(obj, obj.transform, true)
    )

    fn rememberMoved obj =
    (
        append xxPathQueueToolLastState #(obj, obj.transform, false)
    )

    fn restoreLastState =
    (
        if xxPathQueueToolLastState.count == 0 then false
        else
        (
            undo "恢复沿路径排队" on
            (
                for i = xxPathQueueToolLastState.count to 1 by -1 do
                (
                    local item = xxPathQueueToolLastState[i]
                    local obj = item[1]
                    local tm = item[2]
                    local created = item[3]
                    if nodeIsValid obj do
                    (
                        if created then delete obj else obj.transform = tm
                    )
                )
            )
            xxPathQueueToolLastState = #()
            true
        )
    )

    fn makeQueuedNodes samples =
    (
        if not isShapeNode pickedPath then
        (
            messageBox "请先拾取一条样条线路径。" title:"沿路径排队工具"
            #()
        )
        else if samples.count == 0 then
        (
            messageBox "路径采样失败：请检查路径长度、起始/结束百分比、数量或间距。" title:"沿路径排队工具"
            #()
        )
        else
        (
            local resultNodes = #()
            local mode = rdoMode.state
            if mode == 1 then
            (
                if not nodeIsValid sourceObj then
                (
                    messageBox "请先读取一个源物体。" title:"沿路径排队工具"
                    resultNodes
                )
                else
                (
                    for i = 1 to samples.count do
                    (
                        local nm = if chkTestCopy.checked then (uniqueName "__PathQueueTest") else (uniqueName (sourceObj.name + "_PathQueue"))
                        local newObj = copy sourceObj name:nm
                        removePathDeformFromCopy newObj
                        append resultNodes newObj
                        rememberCreated newObj
                    )
                    resultNodes
                )
            )
            else
            (
                local objs = selection as array
                if objs.count == 0 then
                (
                    messageBox "请先选择要重排的多个物体。" title:"沿路径排队工具"
                    resultNodes
                )
                else
                (
                    if chkTestCopy.checked then
                    (
                        for obj in objs do
                        (
                            if obj != pickedPath do
                            (
                                local newObj = copy obj name:(uniqueName ("__PathQueueReorderTest_" + obj.name))
                                removePathDeformFromCopy newObj
                                append resultNodes newObj
                                rememberCreated newObj
                            )
                        )
                    )
                    else
                    (
                        for obj in objs do
                        (
                            if obj != pickedPath do
                            (
                                append resultNodes obj
                                rememberMoved obj
                            )
                        )
                    )
                    resultNodes
                )
            )
        )
    )

    fn applyQueue =
    (
        if not isShapeNode pickedPath then
        (
            messageBox "请先拾取一条样条线路径。" title:"沿路径排队工具"
            false
        )
        else if needsPickedAnchor() and not hasPickedAnchor() then
        (
            messageBox "当前对齐方式是“拾取锚点物体对齐路径”。请先在源物体要贴绿线的位置放一个 Point/Dummy，然后点击“读取贴线锚点”。\n\n包围盒内侧/外侧只是估算，精确贴线不要用估算模式。" title:"沿路径排队工具"
            false
        )
        else if rdoMode.state == 1 and nodeIsValid sourceObj and (getOrientationConflictMessage sourceObj rdoForwardAxis.state rdoUpAxis.state) != "" then
        (
            messageBox (getOrientationConflictMessage sourceObj rdoForwardAxis.state rdoUpAxis.state) title:"沿路径排队工具"
            false
        )
        else
        (
            local samples = collectPercentSamples pickedPath rdoDistribution.state spnCount.value spnSpacing.value spnStart.value spnEnd.value chkIncludeEnd.checked
            local nodes = #()
            local checkMaxErr = 0.0
            local checkCount = 0
            xxPathQueueToolLastState = #()

            undo "沿路径排队" on
            (
                nodes = makeQueuedNodes samples
                if nodes.count > 0 do
                (
                    local n = amin nodes.count samples.count
                    local basePathPoint = getPathPointWorld pickedPath spnStart.value
                    local basePathZ = if basePathPoint == undefined then 0.0 else basePathPoint.z
                    for i = 1 to n do
                    (
                        local p = getPathPointWorld pickedPath samples[i]
                        local tangent = getPathTangentWorld pickedPath samples[i]
                        if p == undefined or tangent == undefined then
                        (
                            messageBox ("第 " + (i as string) + " 个采样点无法取得路径方向。") title:"沿路径排队工具"
                        )
                        else
                        (
                            local anchorLocal = getAnchorLocal nodes[i] rdoAnchor.state rdoForwardAxis.state
                            case rdoHeightMode.state of
                            (
                                1:
                                (
                                    p = pointWithRelativeHeight p basePathZ nodes[i].pos.z spnHeightScale.value
                                    tangent = flattenTangentXY tangent
                                )
                                2:
                                (
                                    p = flattenPointToHeight p nodes[i].pos.z
                                    tangent = flattenTangentXY tangent
                                )
                                3:
                                (
                                    -- Use full path XYZ and 3D tangent.
                                )
                            )
                            if tangent == undefined then
                            (
                                messageBox ("第 " + (i as string) + " 个采样点的俯视方向无法计算。请检查路径是否有重叠点。") title:"沿路径排队工具"
                            )
                            else
                            (
                                local conflictMsg = getOrientationConflictMessage nodes[i] rdoForwardAxis.state rdoUpAxis.state
                                local tm = if conflictMsg == "" then buildPathMatrix p tangent spnSideOffset.value spnForwardOffset.value spnZOffset.value rdoForwardAxis.state rdoUpAxis.state nodes[i] (getAxisLengths nodes[i]) anchorLocal else undefined
                                if tm == undefined then
                                (
                                    local errMsg = if conflictMsg != "" then conflictMsg else if lastBuildPathMatrixError != "" then lastBuildPathMatrixError else "无法构建稳定朝向矩阵。请检查前进轴和上轴。"
                                    messageBox errMsg title:"沿路径排队工具"
                                )
                                else
                                (
                                    nodes[i].transform = tm
                                    if needsPickedAnchor() do
                                    (
                                        local anchorWorld = anchorLocal * nodes[i].transform
                                        local err = distance anchorWorld p
                                        checkMaxErr = amax checkMaxErr err
                                        checkCount += 1
                                    )
                                )
                            )
                        )
                    )
                    select nodes
                )
            )

            if nodes.count > 0 then
            (
                local msg = "沿路径排队完成：处理 " + ((amin nodes.count samples.count) as string) + " 个物体。"
                if checkCount > 0 do msg += ("\n贴线锚点检查：最大误差 " + (checkMaxErr as string))
                messageBox msg title:"沿路径排队工具"
                true
            )
            else false
        )
    )

    on btnPickPath picked obj do
    (
        if isShapeNode obj then
        (
            pickedPath = obj
            lblPath.text = "路径：" + obj.name + "，长度：" + ((getPathLength obj) as string)
        )
        else
        (
            pickedPath = undefined
            lblPath.text = "路径：未拾取"
            messageBox "请选择样条线对象作为路径。" title:"沿路径排队工具"
        )
    )

    on btnReadSource pressed do
    (
        local objs = selection as array
        if objs.count == 0 then
        (
            sourceObj = undefined
            lblSource.text = "源物体：未读取"
            messageBox "请先选择一个源物体。" title:"沿路径排队工具"
        )
        else
        (
            sourceObj = objs[1]
            lblSource.text = "源物体：" + sourceObj.name
        )
    )

    on btnPickAnchor picked obj do
    (
        if nodeIsValid obj then
        (
            pickedAnchor = obj
            lblAnchor.text = "贴线锚点：" + obj.name
        )
        else
        (
            pickedAnchor = undefined
            lblAnchor.text = "锚点：未读取"
        )
    )

    on rdoDistribution changed state do
    (
        spnCount.enabled = (state == 1)
        spnSpacing.enabled = (state == 2)
        chkIncludeEnd.enabled = (state == 2)
    )

    on btnApply pressed do
    (
        applyQueue()
    )

    on btnRestore pressed do
    (
        if restoreLastState() then
            messageBox "已恢复上一次沿路径排队结果。" title:"沿路径排队工具"
        else
            messageBox "当前会话没有可恢复的上一次应用结果。" title:"沿路径排队工具"
    )
)

createDialog xxPathQueueToolRollout
xxPathQueueToolRollout.spnSpacing.enabled = false
xxPathQueueToolRollout.chkIncludeEnd.enabled = false
