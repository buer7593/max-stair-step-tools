/*
  Max 侧墙等宽校正工具 - 中文版

  用途：
  读取 Edge 子对象里选中的一条参考边。默认保留原有“统一线段长度”功能；
  也可以切换到“实际宽度补偿”，固定一侧轮廓并生成等距偏移轮廓。
  补偿模式在弯折处使用斜接，因此连接边长度允许自然变化，但模型视觉宽度保持一致。
  另提供独立的“多选循环边平均统一”：不读取参考边，允许每组循环边内部共享顶点；
  工具按连通关系拆分循环边组，只缩放每组自身的主宽度轴，保留中心、厚度和截面朝向。

  推荐流程：
  1. 选中 Editable Poly / Editable Mesh 侧墙模型，进入 Edge 子对象。
  2. 选中一条正确的参考边，点击“读取当前选中参考边”。
  3. 默认直接应用到当前模型；如需留一份备份，勾选“应用前保留备份复制件”。
  4. 如自动找边不准，改为“只处理当前选中边”，手动选好边集合后再应用。
  5. 如只想统一多个指定循环边，选中至少两组彼此分开的循环边，点击底部平均统一按钮。
*/

try (destroyDialog ::xxSideWallEqualWidthCorrectorRollout) catch()
try (destroyDialog ::xxRibbonWidthNormalizerRollout) catch()

global xxRibbonWidthNormalizerSuppressDialog
if xxRibbonWidthNormalizerSuppressDialog == undefined do xxRibbonWidthNormalizerSuppressDialog = false
global xxRibbonWidthNormalizerLastState = #()
global xxRibbonWidthNormalizerReference = undefined
global xxRibbonWidthNormalizerLastAnalysis = undefined
global xxRibbonWidthNormalizerLastBackup = undefined

rollout xxSideWallEqualWidthCorrectorRollout "侧墙等宽校正" width:440 height:580
(
    local refData = undefined
    local lastCandidates = #()

    groupBox grpRef "第一步：读取参考边" pos:[10,10] width:400 height:125
    button btnReadRef "读取当前选中参考边" pos:[25,38] width:360 height:28
    label lblRef1 "参考边：未读取" pos:[25,75] width:360 height:18
    label lblRef2 "长度 / Z差 / XY差：-" pos:[25,98] width:360 height:18

    groupBox grpFind "第二步：匹配同类边" pos:[10,145] width:400 height:110
    radioButtons rdoApplyMode "应用模式：" labels:#("同方向自动找边", "只处理当前选中边") columns:2 pos:[25,172] default:1
    spinner spnAngle "方向容差(度)：" pos:[25,204] width:165 range:[1,90,12] type:#integer fieldwidth:55
    spinner spnMinLength "最小长度比例%：" pos:[220,204] width:155 range:[1,100,25] type:#integer fieldwidth:55
    label lblCandidates "候选边：未计算" pos:[25,232] width:360 height:18

    groupBox grpApply "第三步：直接应用到当前模型" pos:[10,265] width:420 height:180
    spinner spnTargetLength "目标长度 / 实际宽度：" pos:[25,292] width:235 range:[0.001,100000,10.0] type:#worldUnits fieldwidth:85
    radioButtons rdoTargetMode "处理目标：" labels:#("统一线段长度", "实际宽度补偿") columns:2 pos:[25,320] default:1
    radioButtons rdoFixed "固定端：" labels:#("自动", "外侧端不动", "内侧端不动", "高 Z 端不动", "低 Z 端不动", "中心不动") columns:3 pos:[25,350] default:1
    label lblWidthHint "提示：补偿模式优先选直段参考边；拐角边变长正常" pos:[25,390] width:380 height:18
    checkbox chkBackup "应用前保留备份复制件（可选）" pos:[25,414] checked:false
    button btnApply "直接应用到当前模型" pos:[240,410] width:165 height:26

    groupBox grpMulti "独立功能：多选循环边等宽" pos:[10,455] width:420 height:75
    label lblMultiHint "只缩放各环主宽度轴；中心、厚度和朝向不动" pos:[25,477] width:380 height:18
    button btnAverageSelected "按所选循环边的平均宽度统一" pos:[25,500] width:380 height:26

    button btnRestore "恢复上一次应用" pos:[25,545] width:380 height:24

    fn nodeIsValid n =
    (
        try (isValidNode n) catch (false)
    )

    fn isSupportedMesh obj =
    (
        (classOf obj == Editable_Poly) or (classOf obj == Editable_mesh)
    )

    fn isDirectEditableMesh obj =
    (
        (isSupportedMesh obj) and (try (obj.modifiers.count == 0) catch true)
    )

    fn isDirectEditablePoly obj =
    (
        (classOf obj == Editable_Poly) and (try (obj.modifiers.count == 0) catch true)
    )

    fn canConvertGeometry obj =
    (
        try (superClassOf obj == GeometryClass) catch false
    )

    fn convertCopyToEditablePoly obj newName =
    (
        local tempObj = copy obj name:newName
        try (convertToPoly tempObj) catch()
        tempObj
    )

    fn getVertLocal obj idx =
    (
        if classOf obj == Editable_Poly then
            polyop.getVert obj idx
        else
            getVert obj.mesh idx
    )

    fn setVertLocal obj idx p =
    (
        if classOf obj == Editable_Poly then
            polyop.setVert obj idx p
        else
            setVert obj.mesh idx p
    )

    fn getVertCount obj =
    (
        if classOf obj == Editable_Poly then
            polyop.getNumVerts obj
        else
            getNumVerts obj.mesh
    )

    fn getWorldPos obj idx =
    (
        (getVertLocal obj idx) * obj.transform
    )

    fn getObjectWorldCenter obj =
    (
        local bb = nodeGetBoundingBox obj (matrix3 1)
        (bb[1] + bb[2]) / 2.0
    )

    fn setWorldPos obj idx worldP =
    (
        local newLocal = worldP * (inverse obj.transform)
        setVertLocal obj idx newLocal
    )

    fn baToArray bits =
    (
        local arr = #()
        for i in bits do append arr i
        arr
    )

    fn normalizeSafe v =
    (
        local len = length v
        if len <= 0.000001 then undefined else (v / len)
    )

    fn edgeVertexKey v1 v2 =
    (
        if v1 < v2 then
            ((v1 as string) + ":" + (v2 as string))
        else
            ((v2 as string) + ":" + (v1 as string))
    )

    fn meshEdgeVertsById obj edgeId =
    (
        local faceIndex = ((edgeId - 1) / 3) as integer + 1
        local edgeInFace = (mod (edgeId - 1) 3) + 1
        local f = getFace obj.mesh faceIndex
        if edgeInFace == 1 then #(f.x as integer, f.y as integer)
        else if edgeInFace == 2 then #(f.y as integer, f.z as integer)
        else #(f.z as integer, f.x as integer)
    )

    fn makeEdgeData obj edgeId v1 v2 =
    (
        local p1 = getWorldPos obj v1
        local p2 = getWorldPos obj v2
        local vec = p2 - p1
        local len = length vec
        local dir = normalizeSafe vec
        local dz = abs (p2.z - p1.z)
        local dx = p2.x - p1.x
        local dy = p2.y - p1.y
        local xy = sqrt ((dx * dx) + (dy * dy))
        #(edgeId, v1, v2, p1, p2, len, dir, dz, xy)
    )

    fn getEdgeDataByIdCore obj edgeId =
    (
        if classOf obj == Editable_Poly then
        (
            local verts = baToArray (polyop.getVertsUsingEdge obj edgeId)
            if verts.count == 2 then makeEdgeData obj edgeId verts[1] verts[2] else undefined
        )
        else if classOf obj == Editable_mesh then
        (
            local verts = meshEdgeVertsById obj edgeId
            makeEdgeData obj edgeId verts[1] verts[2]
        )
        else undefined
    )

    fn getEdgeDataById obj edgeId =
    (
        if isDirectEditableMesh obj then
            getEdgeDataByIdCore obj edgeId
        else if canConvertGeometry obj then
        (
            local tempObj = undefined
            local edgeData = undefined
            try
            (
                tempObj = convertCopyToEditablePoly obj (uniqueName "__SideWallReadTemp_DeleteMe")
                if isSupportedMesh tempObj do edgeData = getEdgeDataByIdCore tempObj edgeId
            )
            catch()
            try (if tempObj != undefined do delete tempObj) catch()
            edgeData
        )
        else undefined
    )

    fn getSelectedEdgeIds obj =
    (
        local currentModResult = #()
        try
        (
            local currentObj = modPanel.getCurrentObject()
            if classOf currentObj == Edit_Poly do
            (
                local sel = EditPolyMod.GetSelection currentObj #Edge
                currentModResult = baToArray sel
            )
        )
        catch()

        if currentModResult.count > 0 then return currentModResult

        local modifierResult = #()
        try
        (
            for i = 1 to obj.modifiers.count while modifierResult.count == 0 do
            (
                local m = obj.modifiers[i]
                if classOf m == Edit_Poly do
                (
                    local sel = EditPolyMod.GetSelection m #Edge
                    modifierResult = baToArray sel
                )
            )
        )
        catch()

        if modifierResult.count > 0 then
            modifierResult
        else if classOf obj == Editable_Poly then
            baToArray (polyop.getEdgeSelection obj)
        else if classOf obj == Editable_mesh then
            baToArray (getEdgeSelection obj)
        else
            #()
    )

    fn getAllEdgeIds obj =
    (
        local ids = #()
        if classOf obj == Editable_Poly then
        (
            local count = polyop.getNumEdges obj
            for i = 1 to count do append ids i
        )
        else if classOf obj == Editable_mesh then
        (
            local count = (getNumFaces obj.mesh) * 3
            for i = 1 to count do append ids i
        )
        ids
    )

    fn getFaceNeighborEdgeIds obj edgeId =
    (
        local result = #()
        if classOf obj == Editable_Poly do
        (
            local faceIds = polyop.getFacesUsingEdge obj edgeId
            local neighborBits = #{}
            for faceId in faceIds do neighborBits += polyop.getEdgesUsingFace obj faceId
            result = baToArray neighborBits
        )
        result
    )

    fn getReferenceFromSelection obj =
    (
        if not isSupportedMesh obj then undefined
        else
        (
            local ids = getSelectedEdgeIds obj
            if ids.count != 1 then undefined
            else getEdgeDataById obj ids[1]
        )
    )

    fn clearReference =
    (
        refData = undefined
        lastCandidates = #()
        xxRibbonWidthNormalizerReference = undefined
        xxRibbonWidthNormalizerLastAnalysis = undefined
        lblRef1.text = "参考边：未读取"
        lblRef2.text = "长度 / Z差 / XY差：-"
        lblCandidates.text = "候选边：未计算"
    )

    fn formatEdgeInfo edgeData =
    (
        "长度 " + (formattedPrint edgeData[6] format:".3f") +
        " / Z差 " + (formattedPrint edgeData[8] format:".3f") +
        " / XY差 " + (formattedPrint edgeData[9] format:".3f")
    )

    fn readReference obj =
    (
        local edgeData = getReferenceFromSelection obj
        if edgeData == undefined then
        (
            clearReference()
            false
        )
        else
        (
            refData = #(obj, edgeData)
            xxRibbonWidthNormalizerReference = refData
            spnTargetLength.value = edgeData[6]
            lblRef1.text = "参考边：" + obj.name + " / Edge " + (edgeData[1] as string)
            lblRef2.text = formatEdgeInfo edgeData
            true
        )
    )

    fn isSameDirection candidate refEdge angleDeg minLengthRatio =
    (
        if candidate == undefined or refEdge == undefined then false
        else if candidate[6] <= 0.000001 or candidate[7] == undefined or refEdge[7] == undefined then false
        else
        (
            local minLen = refEdge[6] * (minLengthRatio / 100.0)
            local cosLimit = cos angleDeg
            local d = abs (dot candidate[7] refEdge[7])
            (candidate[6] >= minLen) and (d >= cosLimit)
        )
    )

    fn directionMatches candidate otherEdge angleDeg =
    (
        if candidate == undefined or otherEdge == undefined then false
        else if candidate[7] == undefined or otherEdge[7] == undefined then false
        else (abs (dot candidate[7] otherEdge[7])) >= (cos angleDeg)
    )

    fn meetsReferenceMinLength candidate refEdge minLengthRatio =
    (
        if candidate == undefined or refEdge == undefined then false
        else candidate[6] >= (refEdge[6] * (minLengthRatio / 100.0))
    )

    fn collectCandidateEdges obj =
    (
        if refData == undefined then #()
        else
        (
            local sourceObj = obj
            local workingObj = obj
            local tempObj = undefined
            if not isDirectEditableMesh workingObj and canConvertGeometry workingObj do
            (
                tempObj = convertCopyToEditablePoly workingObj (uniqueName "__SideWallCandidateTemp_DeleteMe")
                workingObj = tempObj
            )
            local refEdge = refData[2]
            local result = #()
            local seenKeys = #()
            if rdoApplyMode.state == 1 then
            (
                local queue = #()
                if classOf workingObj == Editable_Poly then
                (
                    local seedEdge = getEdgeDataById workingObj refEdge[1]
                    if seedEdge != undefined do
                    (
                        append seenKeys (edgeVertexKey seedEdge[2] seedEdge[3])
                        append result seedEdge
                        append queue seedEdge
                    )

                    -- 从参考边沿相邻面逐段追踪，允许弯曲侧墙上的同类边逐渐转向。
                    while queue.count > 0 do
                    (
                        local currentEdge = queue[1]
                        deleteItem queue 1
                        for neighborId in (getFaceNeighborEdgeIds workingObj currentEdge[1]) do
                        (
                            local neighborEdge = getEdgeDataById workingObj neighborId
                            if neighborEdge != undefined do
                            (
                                local key = edgeVertexKey neighborEdge[2] neighborEdge[3]
                                if (findItem seenKeys key) == 0 and
                                   (meetsReferenceMinLength neighborEdge refEdge spnMinLength.value) and
                                   (directionMatches neighborEdge currentEdge spnAngle.value) do
                                (
                                    append seenKeys key
                                    append result neighborEdge
                                    append queue neighborEdge
                                )
                            )
                        )
                    )
                )
                else
                (
                    -- Editable Mesh 没有稳定的多边形对边关系，保留绝对方向匹配作为兼容回退。
                    for id in (getAllEdgeIds workingObj) do
                    (
                        local edgeData = getEdgeDataById workingObj id
                        if isSameDirection edgeData refEdge spnAngle.value spnMinLength.value do
                        (
                            local key = edgeVertexKey edgeData[2] edgeData[3]
                            if (findItem seenKeys key) == 0 do
                            (
                                append seenKeys key
                                append result edgeData
                            )
                        )
                    )
                )
            )
            else
            (
                -- 手动模式尊重用户明确选择，不再用参考边的绝对方向二次过滤。
                for id in (getSelectedEdgeIds sourceObj) do
                (
                    local edgeData = getEdgeDataById workingObj id
                    if edgeData != undefined and edgeData[6] > 0.000001 do
                    (
                        local key = edgeVertexKey edgeData[2] edgeData[3]
                        if (findItem seenKeys key) == 0 do
                        (
                            append seenKeys key
                            append result edgeData
                        )
                    )
                )
            )
            try (if tempObj != undefined do delete tempObj) catch()
            lastCandidates = result
            lblCandidates.text = "候选边：" + (result.count as string)
            xxRibbonWidthNormalizerLastAnalysis = #(refEdge[6], result.count)
            result
        )
    )

    fn storeState obj =
    (
        local state = #()
        local count = getVertCount obj
        for i = 1 to count do append state #(i, getVertLocal obj i)
        #(obj, classOf obj, state)
    )

    fn restoreState stateData =
    (
        local obj = stateData[1]
        local data = stateData[3]
        if nodeIsValid obj and isSupportedMesh obj do
        (
            for item in data do setVertLocal obj item[1] item[2]
            update obj
        )
    )

    fn addTarget targets idx worldP =
    (
        local found = false
        for item in targets while not found do
        (
            if item[1] == idx do
            (
                item[2] += worldP
                item[3] += 1
                found = true
            )
        )
        if not found do append targets #(idx, worldP, 1)
    )

    fn xyDistanceFromCenter p center =
    (
        local dx = p.x - center.x
        local dy = p.y - center.y
        sqrt ((dx * dx) + (dy * dy))
    )

    fn edgeSharesVertex edgeA edgeB =
    (
        (edgeA[2] == edgeB[2]) or (edgeA[2] == edgeB[3]) or
        (edgeA[3] == edgeB[2]) or (edgeA[3] == edgeB[3])
    )

    fn buildSelectedEdgeComponents selectedEdges =
    (
        local components = #()
        local unvisited = for i = 1 to selectedEdges.count collect i
        while unvisited.count > 0 do
        (
            local seed = unvisited[1]
            local component = #(seed)
            local frontier = #(seed)
            deleteItem unvisited 1
            while frontier.count > 0 do
            (
                local current = frontier[1]
                deleteItem frontier 1
                local remaining = for edgeIndex in unvisited collect edgeIndex
                for edgeIndex in remaining do
                (
                    if edgeSharesVertex selectedEdges[current] selectedEdges[edgeIndex] do
                    (
                        append component edgeIndex
                        append frontier edgeIndex
                        local removeIndex = findItem unvisited edgeIndex
                        if removeIndex > 0 do deleteItem unvisited removeIndex
                    )
                )
            )
            append components component
        )
        components
    )

    fn edgeEndpointPosition edgeData vertId =
    (
        if edgeData[2] == vertId then edgeData[4] else edgeData[5]
    )

    fn componentVertexIds candidates componentEdgeIds =
    (
        local ids = #()
        for edgeIndex in componentEdgeIds do
        (
            local edgeData = candidates[edgeIndex]
            if (findItem ids edgeData[2]) == 0 do append ids edgeData[2]
            if (findItem ids edgeData[3]) == 0 do append ids edgeData[3]
        )
        ids
    )

    fn componentCenter obj vertIds =
    (
        local center = [0.0, 0.0, 0.0]
        for vertId in vertIds do center += getWorldPos obj vertId
        center / (vertIds.count as float)
    )

    fn componentProjectionSpan obj vertIds axis =
    (
        local minProjection = undefined
        local maxProjection = undefined
        for vertId in vertIds do
        (
            local projection = dot (getWorldPos obj vertId) axis
            if minProjection == undefined or projection < minProjection do minProjection = projection
            if maxProjection == undefined or projection > maxProjection do maxProjection = projection
        )
        if minProjection == undefined then 0.0 else (maxProjection - minProjection)
    )

    fn componentWidthAxisData obj candidates component =
    (
        local vertIds = componentVertexIds candidates component
        local bestAxis = undefined
        local bestSpan = 0.0
        for edgeIndex in component do
        (
            local edgeData = candidates[edgeIndex]
            local axis = normalizeSafe (edgeData[5] - edgeData[4])
            if axis != undefined do
            (
                local currentSpan = componentProjectionSpan obj vertIds axis
                if currentSpan > bestSpan do
                (
                    bestAxis = axis
                    bestSpan = currentSpan
                )
            )
        )
        if bestAxis == undefined then
            undefined
        else
            #(vertIds, (componentCenter obj vertIds), bestSpan, component.count, bestAxis)
    )

    fn analyzeSelectedWidthLoops obj =
    (
        local selectedIds = getSelectedEdgeIds obj
        if selectedIds.count < 2 then
            #(false, "请至少选择 2 组彼此分开的循环边。")
        else
        (
            local selectedEdges = #()
            local seenKeys = #()
            local invalidEdge = false
            for edgeId in selectedIds while not invalidEdge do
            (
                local edgeData = undefined
                try (edgeData = getEdgeDataByIdCore obj edgeId) catch()
                if edgeData == undefined or edgeData[6] <= 0.000001 or edgeData[7] == undefined then
                    invalidEdge = true
                else
                (
                    local key = edgeVertexKey edgeData[2] edgeData[3]
                    if (findItem seenKeys key) == 0 do
                    (
                        append seenKeys key
                        append selectedEdges edgeData
                    )
                )
            )

            if invalidEdge then
                #(false, "所选循环边中存在无法读取或长度为零的边，未修改模型。")
            else
            (
                local components = buildSelectedEdgeComponents selectedEdges
                if components.count < 2 then
                    #(false, "当前选择只识别到 1 组连通循环边。请再选择至少 1 组与它分开的循环边。")
                else
                (
                    local selectedLoops = #()
                    local totalWidth = 0.0
                    local invalidLoop = false
                    for component in components while not invalidLoop do
                    (
                        local widthData = componentWidthAxisData obj selectedEdges component
                        if widthData == undefined or widthData[1].count < 2 or widthData[3] <= 0.000001 then
                            invalidLoop = true
                        else
                        (
                            append selectedLoops widthData
                            totalWidth += widthData[3]
                        )
                    )

                    if invalidLoop then
                        #(false, "至少一组循环边没有有效宽度跨度，未修改模型。")
                    else
                        #(true, selectedLoops, (totalWidth / selectedLoops.count), selectedEdges.count)
                )
            )
        )
    )

    fn maxSelectedLoopWidthError obj selectedLoops targetWidth =
    (
        local maxError = 0.0
        for loopData in selectedLoops do
        (
            local currentError = abs ((componentProjectionSpan obj loopData[1] loopData[5]) - targetWidth)
            if currentError > maxError do maxError = currentError
        )
        maxError
    )

    fn componentExtremeVertex candidates componentEdgeIds center useHorizontalWidthMode fixedMode =
    (
        local vertIds = componentVertexIds candidates componentEdgeIds
        local wanted = undefined
        local wantedMetric = undefined
        local preferHigh = true
        local useXYMetric = useHorizontalWidthMode
        if fixedMode == 2 then useXYMetric = true
        else if fixedMode == 3 then
        (
            useXYMetric = true
            preferHigh = false
        )
        else if fixedMode == 4 then useXYMetric = false
        else if fixedMode == 5 then
        (
            useXYMetric = false
            preferHigh = false
        )

        for vertId in vertIds do
        (
            local p = undefined
            for edgeIndex in componentEdgeIds while p == undefined do
            (
                local edgeData = candidates[edgeIndex]
                if edgeData[2] == vertId then p = edgeData[4]
                else if edgeData[3] == vertId then p = edgeData[5]
            )
            if p != undefined do
            (
                local metric = if useXYMetric then (xyDistanceFromCenter p center) else p.z
                if wanted == undefined then
                (
                    wanted = vertId
                    wantedMetric = metric
                )
                else if preferHigh and metric > wantedMetric then
                (
                    wanted = vertId
                    wantedMetric = metric
                )
                else if (not preferHigh) and metric < wantedMetric then
                (
                    wanted = vertId
                    wantedMetric = metric
                )
            )
        )
        wanted
    )

    fn addLengthComponentTargets candidates componentEdgeIds targets center useHorizontalWidthMode fixedMode targetLength =
    (
        local anchorId = componentExtremeVertex candidates componentEdgeIds center useHorizontalWidthMode fixedMode
        if anchorId == undefined then false
        else
        (
            local assignedIds = #()
            local assignedPositions = #()
            local anchorEdge = undefined
            for edgeIndex in componentEdgeIds while anchorEdge == undefined do
            (
                local edgeData = candidates[edgeIndex]
                if edgeData[2] == anchorId or edgeData[3] == anchorId do anchorEdge = edgeData
            )
            if anchorEdge == undefined then false
            else
            (
                append assignedIds anchorId
                append assignedPositions (edgeEndpointPosition anchorEdge anchorId)
                local pending = for edgeIndex in componentEdgeIds collect edgeIndex
                local madeProgress = true
                while pending.count > 0 and madeProgress do
                (
                    madeProgress = false
                    local nextPending = #()
                    for edgeIndex in pending do
                    (
                        local edgeData = candidates[edgeIndex]
                        local v1 = edgeData[2]
                        local v2 = edgeData[3]
                        local assigned1 = findItem assignedIds v1
                        local assigned2 = findItem assignedIds v2
                        if assigned1 > 0 and assigned2 == 0 then
                        (
                            local fromP = assignedPositions[assigned1]
                            local originalFromP = edgeData[4]
                            local otherP = edgeData[5]
                            local moveDir = normalizeSafe (otherP - originalFromP)
                            if moveDir != undefined do
                            (
                                append assignedIds v2
                                append assignedPositions (fromP + (moveDir * targetLength))
                                madeProgress = true
                            )
                        )
                        else if assigned2 > 0 and assigned1 == 0 then
                        (
                            local fromP = assignedPositions[assigned2]
                            local originalFromP = edgeData[5]
                            local otherP = edgeData[4]
                            local moveDir = normalizeSafe (otherP - originalFromP)
                            if moveDir != undefined do
                            (
                                append assignedIds v1
                                append assignedPositions (fromP + (moveDir * targetLength))
                                madeProgress = true
                            )
                        )
                        else if assigned1 == 0 and assigned2 == 0 do append nextPending edgeIndex
                    )
                    pending = nextPending
                )

                for i = 1 to assignedIds.count do addTarget targets assignedIds[i] assignedPositions[i]
                true
            )
        )
    )

    fn maxCandidateLengthError obj candidates targetLength =
    (
        local maxError = 0.0
        for edgeData in candidates do
        (
            local p1 = getWorldPos obj edgeData[2]
            local p2 = getWorldPos obj edgeData[3]
            local currentError = abs ((length (p2 - p1)) - targetLength)
            if currentError > maxError do maxError = currentError
        )
        maxError
    )

    fn applySelectedWidthLoopsAverage obj selectedLoops targetWidth =
    (
        local targets = #()
        local expectedTargetCount = 0
        for loopData in selectedLoops do
        (
            local scaleFactor = targetWidth / loopData[3]
            local widthAxis = loopData[5]
            for vertId in loopData[1] do
            (
                local currentP = getWorldPos obj vertId
                local delta = currentP - loopData[2]
                local widthOffset = widthAxis * (dot delta widthAxis)
                local fixedOffset = delta - widthOffset
                local targetP = loopData[2] + fixedOffset + (widthOffset * scaleFactor)
                addTarget targets vertId targetP
                expectedTargetCount += 1
            )
        )

        if targets.count != expectedTargetCount then false
        else
        (
            for item in targets do setWorldPos obj item[1] item[2]
            update obj
            local maxError = maxSelectedLoopWidthError obj selectedLoops targetWidth
            local tolerance = (abs targetWidth) * 0.00001
            if tolerance < 0.0001 do tolerance = 0.0001
            local validationPassed = maxError <= tolerance
            xxRibbonWidthNormalizerLastAnalysis = #(targetWidth, selectedLoops.count, maxError, validationPassed, expectedTargetCount)
            true
        )
    )

    fn applyReferenceLength obj targetLength fixedMode =
    (
        local candidates = collectCandidateEdges obj
        if candidates.count == 0 then false
        else
        (
            local targets = #()
            local center = getObjectWorldCenter obj
            local refEdge = if refData != undefined then refData[2] else undefined
            local useHorizontalWidthMode = false
            if refEdge != undefined do useHorizontalWidthMode = refEdge[9] >= refEdge[8]
            if fixedMode == 6 then
            (
                for edgeData in candidates do
                (
                    local p1 = edgeData[4]
                    local p2 = edgeData[5]
                    local edgeCenter = (p1 + p2) / 2.0
                    local p1Dir = normalizeSafe (p1 - edgeCenter)
                    local p2Dir = normalizeSafe (p2 - edgeCenter)
                    if p1Dir != undefined do addTarget targets edgeData[2] (edgeCenter + (p1Dir * (targetLength / 2.0)))
                    if p2Dir != undefined do addTarget targets edgeData[3] (edgeCenter + (p2Dir * (targetLength / 2.0)))
                )
            )
            else
            (
                local unvisited = #()
                for i = 1 to candidates.count do append unvisited i
                while unvisited.count > 0 do
                (
                    local seed = unvisited[1]
                    local component = #(seed)
                    local frontier = #(seed)
                    deleteItem unvisited 1
                    while frontier.count > 0 do
                    (
                        local current = frontier[1]
                        deleteItem frontier 1
                        local remaining = for candidateIndex in unvisited collect candidateIndex
                        for candidateIndex in remaining do
                        (
                            if edgeSharesVertex candidates[current] candidates[candidateIndex] do
                            (
                                append component candidateIndex
                                append frontier candidateIndex
                                local removeIndex = findItem unvisited candidateIndex
                                if removeIndex > 0 do deleteItem unvisited removeIndex
                            )
                        )
                    )
                    addLengthComponentTargets candidates component targets center useHorizontalWidthMode fixedMode targetLength
                )
            )

            if targets.count == 0 then false
            else
            (
                for item in targets do
                (
                    local avgWorld = item[2] / item[3]
                    setWorldPos obj item[1] avgWorld
                )
                update obj
                local maxError = maxCandidateLengthError obj candidates targetLength
                local tolerance = (abs targetLength) * 0.00001
                if tolerance < 0.0001 do tolerance = 0.0001
                local validationPassed = maxError <= tolerance
                xxRibbonWidthNormalizerLastAnalysis = #(targetLength, candidates.count, maxError, validationPassed)
                true
            )
        )
    )

    fn otherEdgeVertex edgeData vertId =
    (
        if edgeData[2] == vertId then edgeData[3] else edgeData[2]
    )

    fn candidateEdgesShareFace obj edgeA edgeB =
    (
        if (classOf obj != Editable_Poly) or (edgeSharesVertex edgeA edgeB) then false
        else
        (
            local facesA = polyop.getFacesUsingEdge obj edgeA[1]
            local facesB = polyop.getFacesUsingEdge obj edgeB[1]
            local commonFaces = facesA * facesB
            commonFaces.numberSet > 0
        )
    )

    fn componentNeighborIndices obj candidates component candidateIndex =
    (
        local neighbors = #()
        for otherIndex in component where otherIndex != candidateIndex do
        (
            if candidateEdgesShareFace obj candidates[candidateIndex] candidates[otherIndex] do
                append neighbors otherIndex
        )
        neighbors
    )

    fn buildCandidateComponents obj candidates =
    (
        local components = #()
        local unvisited = for i = 1 to candidates.count collect i
        while unvisited.count > 0 do
        (
            local seed = unvisited[1]
            local component = #(seed)
            local frontier = #(seed)
            deleteItem unvisited 1
            while frontier.count > 0 do
            (
                local current = frontier[1]
                deleteItem frontier 1
                local remaining = for candidateIndex in unvisited collect candidateIndex
                for candidateIndex in remaining do
                (
                    if candidateEdgesShareFace obj candidates[current] candidates[candidateIndex] do
                    (
                        append component candidateIndex
                        append frontier candidateIndex
                        local removeIndex = findItem unvisited candidateIndex
                        if removeIndex > 0 do deleteItem unvisited removeIndex
                    )
                )
            )
            append components component
        )
        components
    )

    fn orderCandidateComponent obj candidates component =
    (
        if component.count < 2 then undefined
        else
        (
            local startIndex = undefined
            for candidateIndex in component do
            (
                local degree = (componentNeighborIndices obj candidates component candidateIndex).count
                if degree > 2 then return undefined
                if startIndex == undefined and degree == 1 do startIndex = candidateIndex
            )
            if startIndex == undefined do startIndex = component[1]

            local ordered = #()
            local visited = #()
            local current = startIndex
            while current != undefined and ordered.count < component.count do
            (
                append ordered current
                append visited current
                local nextIndex = undefined
                local neighbors = componentNeighborIndices obj candidates component current
                for neighborIndex in neighbors while nextIndex == undefined do
                (
                    if (findItem visited neighborIndex) == 0 do nextIndex = neighborIndex
                )
                current = nextIndex
            )
            if ordered.count == component.count then ordered else undefined
        )
    )

    fn verticesShareTopologyEdge obj vertA vertB =
    (
        local vertBits = #{}
        vertBits[vertA] = true
        local edgeBits = polyop.getEdgesUsingVert obj vertBits
        local connected = false
        for edgeId in edgeBits while not connected do
        (
            local edgeVerts = baToArray (polyop.getVertsUsingEdge obj edgeId)
            if (findItem edgeVerts vertB) > 0 do connected = true
        )
        connected
    )

    fn chooseInitialAnchor edgeData center useHorizontalWidthMode fixedMode =
    (
        local effectiveMode = fixedMode
        if (effectiveMode == 1) or (effectiveMode == 6) do
            effectiveMode = if useHorizontalWidthMode then 2 else 4

        local p1 = edgeData[4]
        local p2 = edgeData[5]
        if effectiveMode == 2 then
        (
            if (xyDistanceFromCenter p1 center) >= (xyDistanceFromCenter p2 center) then edgeData[2] else edgeData[3]
        )
        else if effectiveMode == 3 then
        (
            if (xyDistanceFromCenter p1 center) <= (xyDistanceFromCenter p2 center) then edgeData[2] else edgeData[3]
        )
        else if effectiveMode == 4 then
        (
            if p1.z >= p2.z then edgeData[2] else edgeData[3]
        )
        else
        (
            if p1.z <= p2.z then edgeData[2] else edgeData[3]
        )
    )

    fn connectedEndpointOnSameBoundary obj currentEdge currentAnchor nextEdge =
    (
        local v1Connected = verticesShareTopologyEdge obj currentAnchor nextEdge[2]
        local v2Connected = verticesShareTopologyEdge obj currentAnchor nextEdge[3]
        if v1Connected and (not v2Connected) then nextEdge[2]
        else if v2Connected and (not v1Connected) then nextEdge[3]
        else
        (
            local currentP = edgeEndpointPosition currentEdge currentAnchor
            if (length (nextEdge[4] - currentP)) <= (length (nextEdge[5] - currentP)) then nextEdge[2] else nextEdge[3]
        )
    )

    fn buildOrientedComponent obj candidates ordered center useHorizontalWidthMode fixedMode =
    (
        local oriented = #()
        local firstEdge = candidates[ordered[1]]
        local firstAnchor = chooseInitialAnchor firstEdge center useHorizontalWidthMode fixedMode
        append oriented #(firstEdge, firstAnchor, (otherEdgeVertex firstEdge firstAnchor))

        for i = 2 to ordered.count do
        (
            local previous = oriented[i - 1]
            local nextEdge = candidates[ordered[i]]
            local nextAnchor = connectedEndpointOnSameBoundary obj previous[1] previous[2] nextEdge
            append oriented #(nextEdge, nextAnchor, (otherEdgeVertex nextEdge nextAnchor))
        )
        oriented
    )

    fn segmentWidthNormal guideP1 guideP2 widthHint1 widthHint2 =
    (
        local tangent = normalizeSafe (guideP2 - guideP1)
        if tangent == undefined then undefined
        else
        (
            local hint = (widthHint1 + widthHint2) / 2.0
            local perpendicular = hint - (tangent * (dot hint tangent))
            normalizeSafe perpendicular
        )
    )

    fn miterOffset previousNormal nextNormal offsetDistance =
    (
        local miterDirection = normalizeSafe (previousNormal + nextNormal)
        if miterDirection == undefined then undefined
        else
        (
            local d1 = dot miterDirection previousNormal
            local d2 = dot miterDirection nextNormal
            local denominator = (d1 * d1) + (d2 * d2)
            if denominator <= 0.000001 then undefined
            else
            (
                local scale = offsetDistance * (d1 + d2) / denominator
                if (abs scale) > ((abs offsetDistance) * 100.0) then undefined else (miterDirection * scale)
            )
        )
    )

    fn addTrueWidthComponentTargets obj candidates ordered targets validationSegments center useHorizontalWidthMode fixedMode targetWidth =
    (
        local oriented = buildOrientedComponent obj candidates ordered center useHorizontalWidthMode fixedMode
        local pointCount = oriented.count
        if pointCount < 2 then false
        else
        (
            local isClosed = ((componentNeighborIndices obj candidates ordered ordered[1]).count == 2) and (pointCount > 2)
            local guidePoints = #()
            local widthHints = #()
            for item in oriented do
            (
                local anchorP = edgeEndpointPosition item[1] item[2]
                local movingP = edgeEndpointPosition item[1] item[3]
                if fixedMode == 6 then
                (
                    append guidePoints ((anchorP + movingP) / 2.0)
                )
                else
                (
                    append guidePoints anchorP
                )
                append widthHints (movingP - anchorP)
            )

            local segmentCount = if isClosed then pointCount else (pointCount - 1)
            local segmentNormals = #()
            for i = 1 to segmentCount do
            (
                local nextIndex = if i == pointCount then 1 else (i + 1)
                local segmentNormal = segmentWidthNormal guidePoints[i] guidePoints[nextIndex] widthHints[i] widthHints[nextIndex]
                if segmentNormal == undefined then return false
                append segmentNormals segmentNormal
            )

            local offsetDistance = if fixedMode == 6 then (targetWidth / 2.0) else targetWidth
            local offsets = #()
            for i = 1 to pointCount do
            (
                local offset = undefined
                if (not isClosed) and (i == 1) then
                    offset = segmentNormals[1] * offsetDistance
                else if (not isClosed) and (i == pointCount) then
                    offset = segmentNormals[segmentCount] * offsetDistance
                else
                (
                    local previousNormalIndex = if i == 1 then segmentCount else (i - 1)
                    local nextNormalIndex = if i > segmentCount then 1 else i
                    offset = miterOffset segmentNormals[previousNormalIndex] segmentNormals[nextNormalIndex] offsetDistance
                )
                if offset == undefined then return false
                append offsets offset
            )

            for i = 1 to pointCount do
            (
                local anchorId = oriented[i][2]
                local movingId = oriented[i][3]
                if fixedMode == 6 then
                (
                    addTarget targets anchorId (guidePoints[i] - offsets[i])
                    addTarget targets movingId (guidePoints[i] + offsets[i])
                )
                else
                (
                    addTarget targets movingId (guidePoints[i] + offsets[i])
                )
            )

            for i = 1 to segmentCount do
            (
                local nextIndex = if i == pointCount then 1 else (i + 1)
                append validationSegments #(oriented[i][2], oriented[nextIndex][2], oriented[i][3], oriented[nextIndex][3])
            )
            true
        )
    )

    fn maxActualWidthError obj validationSegments targetWidth =
    (
        local maxError = 0.0
        for segment in validationSegments do
        (
            local anchorP1 = getWorldPos obj segment[1]
            local anchorP2 = getWorldPos obj segment[2]
            local movingP1 = getWorldPos obj segment[3]
            local movingP2 = getWorldPos obj segment[4]
            local normal = segmentWidthNormal anchorP1 anchorP2 (movingP1 - anchorP1) (movingP2 - anchorP2)
            if normal == undefined then return 1000000000.0
            local width1 = abs (dot (movingP1 - anchorP1) normal)
            local width2 = abs (dot (movingP2 - anchorP2) normal)
            local error1 = abs (width1 - targetWidth)
            local error2 = abs (width2 - targetWidth)
            if error1 > maxError do maxError = error1
            if error2 > maxError do maxError = error2
        )
        maxError
    )

    fn applyReferenceWidth obj targetWidth fixedMode =
    (
        local candidates = collectCandidateEdges obj
        if candidates.count == 0 then false
        else
        (
            local targets = #()
            local validationSegments = #()
            local center = getObjectWorldCenter obj
            local refEdge = if refData != undefined then refData[2] else undefined
            local useHorizontalWidthMode = false
            if refEdge != undefined do useHorizontalWidthMode = refEdge[9] >= refEdge[8]
            local components = buildCandidateComponents obj candidates
            local buildSucceeded = true
            for component in components while buildSucceeded do
            (
                local ordered = orderCandidateComponent obj candidates component
                if ordered == undefined then
                    buildSucceeded = false
                else if not (addTrueWidthComponentTargets obj candidates ordered targets validationSegments center useHorizontalWidthMode fixedMode targetWidth) then
                    buildSucceeded = false
            )

            if (not buildSucceeded) or (validationSegments.count == 0) then false
            else
            (
                for item in targets do
                (
                    local avgWorld = item[2] / item[3]
                    setWorldPos obj item[1] avgWorld
                )
                update obj
                local maxError = maxActualWidthError obj validationSegments targetWidth
                local tolerance = (abs targetWidth) * 0.00001
                if tolerance < 0.0001 do tolerance = 0.0001
                local validationPassed = maxError <= tolerance
                xxRibbonWidthNormalizerLastAnalysis = #(targetWidth, candidates.count, maxError, validationPassed)
                true
            )
        )
    )

    on btnReadRef pressed do
    (
        if selection.count != 1 then
        (
            messageBox "请先选择一个 Editable Poly / Editable Mesh 模型，并在 Edge 子对象里选中 1 条参考边。" title:"侧墙等宽校正"
        )
        else
        (
            local obj = selection[1]
            if readReference obj then
            (
                local c = collectCandidateEdges obj
                if c.count == 0 do lblCandidates.text = "候选边：0（请调大方向容差或改用手动选择）"
                format "已读取参考边：%，%。\n" obj.name lblRef2.text
            )
            else
            (
                messageBox "读取失败：请进入 Edge 子对象模式，并且只选中 1 条参考边。带修改器对象请确认选中的是 Edit Poly 修改器里的边。" title:"侧墙等宽校正"
            )
        )
    )

    on rdoApplyMode changed state do
    (
        if selection.count == 1 and refData != undefined do collectCandidateEdges selection[1]
    )

    on spnAngle changed val do
    (
        if selection.count == 1 and refData != undefined do collectCandidateEdges selection[1]
    )

    on spnMinLength changed val do
    (
        if selection.count == 1 and refData != undefined do collectCandidateEdges selection[1]
    )

    on btnApply pressed do
    (
        if selection.count != 1 then
        (
            messageBox "请先选择一个侧墙模型。" title:"侧墙等宽校正"
        )
        else
        (
            local obj = selection[1]
            local referenceReady = false
            if refData != undefined and nodeIsValid refData[1] and refData[1] == obj then
                referenceReady = true
            else
                referenceReady = readReference obj

            if not referenceReady then
            (
                messageBox "请在当前模型的 Edge 子对象里只选中 1 条参考边，然后读取或直接应用。" title:"侧墙等宽校正"
            )
            else if not isDirectEditableMesh obj then
            (
                messageBox "当前对象带修改器或不是可直接编辑的 Editable Poly/Mesh。请先转为 Editable Poly，再直接应用；工具不会自动塌陷修改器。" title:"侧墙等宽校正"
            )
            else if rdoTargetMode.state == 2 and not (isDirectEditablePoly obj) then
            (
                messageBox "“实际宽度补偿”需要连续四边面的 Editable Poly，才能识别两侧轮廓。请先手动转为 Editable Poly；“统一线段长度”仍可用于 Editable Mesh。" title:"侧墙等宽校正"
            )
            else
            (
                local candidates = collectCandidateEdges obj
                if candidates.count == 0 then
                (
                    messageBox "应用失败：没有找到候选边。请调大方向容差，或切换为“只处理当前选中边”后手动选择边集合。" title:"侧墙等宽校正"
                )
                else
                (
                    local applied = false
                    xxRibbonWidthNormalizerLastState = #(storeState obj)
                    xxRibbonWidthNormalizerLastBackup = undefined
                    undo "侧墙等宽校正（当前模型）" on
                    (
                        if chkBackup.checked do
                        (
                            local backupObj = copy obj name:(uniqueName (obj.name + "_侧墙统一前备份"))
                            hide backupObj
                            xxRibbonWidthNormalizerLastBackup = backupObj
                        )
                        if rdoTargetMode.state == 1 then
                            applied = applyReferenceLength obj spnTargetLength.value rdoFixed.state
                        else
                            applied = applyReferenceWidth obj spnTargetLength.value rdoFixed.state
                    )
                    if applied then
                    (
                        local modeName = if rdoTargetMode.state == 1 then "统一线段长度" else "实际宽度补偿"
                        local validationPassed = true
                        if xxRibbonWidthNormalizerLastAnalysis != undefined and xxRibbonWidthNormalizerLastAnalysis.count >= 4 do
                            validationPassed = xxRibbonWidthNormalizerLastAnalysis[4]
                        if validationPassed then
                            lblCandidates.text = ("已应用：" + (candidates.count as string) + " 条候选边")
                        else
                            lblCandidates.text = ("已应用：" + (candidates.count as string) + " 条；严格校验误差偏大")
                        format "侧墙等宽校正完成：直接修改 %，模式 %，目标值 %，候选边 %，最大误差 %。\n" obj.name modeName spnTargetLength.value candidates.count xxRibbonWidthNormalizerLastAnalysis[3]
                        if not validationPassed do
                            format "应用完成，但严格误差校验未通过：模型已写入，最大测量误差 %；请按视口结果判断，需要时使用 Max Undo。\n" xxRibbonWidthNormalizerLastAnalysis[3]
                    )
                    else if rdoTargetMode.state == 1 then
                        messageBox "应用前计算失败：候选边没有生成有效顶点目标，候选顶点未写入。" title:"侧墙等宽校正"
                    else
                        messageBox "应用前计算失败：候选边没有形成可计算的连续面带，或弯折过于尖锐，候选顶点未写入。" title:"侧墙等宽校正"
                )
            )
        )
    )

    on btnAverageSelected pressed do
    (
        if selection.count != 1 then
        (
            messageBox "请先选择一个侧墙模型，并在 Edge 子对象里选择至少 2 组彼此分开的循环边。" title:"侧墙等宽校正"
        )
        else
        (
            local obj = selection[1]
            if not isDirectEditableMesh obj then
            (
                messageBox "当前对象带修改器或不是可直接编辑的 Editable Poly/Mesh。请先手动转为 Editable Poly；工具不会自动塌陷修改器。" title:"侧墙等宽校正"
            )
            else
            (
                local selectedAnalysis = analyzeSelectedWidthLoops obj
                if not selectedAnalysis[1] then
                (
                    messageBox (selectedAnalysis[2]) title:"侧墙等宽校正"
                )
                else
                (
                    local selectedLoops = selectedAnalysis[2]
                    local averageWidth = selectedAnalysis[3]
                    local selectedEdgeCount = selectedAnalysis[4]
                    local applied = false
                    xxRibbonWidthNormalizerLastState = #(storeState obj)
                    xxRibbonWidthNormalizerLastBackup = undefined
                    undo "侧墙等宽校正（多选边平均）" on
                    (
                        if chkBackup.checked do
                        (
                            local backupObj = copy obj name:(uniqueName (obj.name + "_多选循环边统一前备份"))
                            hide backupObj
                            xxRibbonWidthNormalizerLastBackup = backupObj
                        )
                        applied = applySelectedWidthLoopsAverage obj selectedLoops averageWidth
                    )

                    if applied then
                    (
                        spnTargetLength.value = averageWidth
                        local validationPassed = xxRibbonWidthNormalizerLastAnalysis[4]
                        if validationPassed then
                            lblCandidates.text = ("已统一：" + (selectedLoops.count as string) + " 组 / " + (selectedEdgeCount as string) + " 条边；宽度 " + (formattedPrint averageWidth format:".3f"))
                        else
                            lblCandidates.text = ("已统一：" + (selectedLoops.count as string) + " 组；严格校验误差偏大")
                        format "多选循环边统一完成：直接修改 %，循环组 %，所选边 %，平均宽度 %，最大误差 %；各组中心、厚度和截面朝向保持不变。\n" obj.name selectedLoops.count selectedEdgeCount averageWidth xxRibbonWidthNormalizerLastAnalysis[3]
                        if not validationPassed do
                            format "应用完成，但严格误差校验未通过：模型已写入，最大测量误差 %；需要时使用 Max Undo。\n" xxRibbonWidthNormalizerLastAnalysis[3]
                    )
                    else
                    (
                        messageBox "应用前计算失败：没有生成完整的循环边顶点目标，模型未修改。" title:"侧墙等宽校正"
                    )
                )
            )
        )
    )

    on btnRestore pressed do
    (
        if xxRibbonWidthNormalizerLastState.count == 0 then
        (
            messageBox "当前会话没有可恢复的上一次应用结果。" title:"侧墙等宽校正"
        )
        else
        (
            undo "恢复侧墙等宽校正" on
            (
                for stateData in xxRibbonWidthNormalizerLastState do restoreState stateData
            )
        )
    )
)

if xxRibbonWidthNormalizerSuppressDialog != true do createDialog xxSideWallEqualWidthCorrectorRollout
