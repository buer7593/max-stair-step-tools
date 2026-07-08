/*
  Max 侧墙参考边统一工具 - 中文版

  用途：
  读取 Edge 子对象里选中的一条参考边，把这条边的长度和方向应用到同类侧墙边。
  这个工具不再自动猜竖列，避免把顶面、厚度面和侧面顶点混在一起。

  推荐流程：
  1. 选中 Editable Poly / Editable Mesh 侧墙模型，进入 Edge 子对象。
  2. 选中一条正确的参考边，点击“读取当前选中参考边”。
  3. 保持“只生成测试复制件”勾选，先检查效果。
  4. 如自动找边不准，改为“只处理当前选中边”，手动选好边集合后再应用。
*/

try (destroyDialog ::xxRibbonWidthNormalizerRollout) catch()

global xxRibbonWidthNormalizerLastState = #()
global xxRibbonWidthNormalizerReference = undefined
global xxRibbonWidthNormalizerLastAnalysis = undefined

rollout xxRibbonWidthNormalizerRollout "侧墙参考边统一" width:440 height:475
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

    groupBox grpApply "第三步：应用参考边长度" pos:[10,265] width:420 height:155
    spinner spnTargetLength "目标长度：" pos:[25,292] width:205 range:[0.001,100000,10.0] type:#worldUnits fieldwidth:85
    radioButtons rdoFixed "固定端：" labels:#("自动", "外侧端不动", "内侧端不动", "高 Z 端不动", "低 Z 端不动", "中心不动") columns:3 pos:[25,322] default:1
    checkbox chkTestCopy "只生成测试复制件" pos:[25,387] checked:true
    button btnApply "应用到当前选择" pos:[240,383] width:165 height:26

    button btnRestore "恢复上一次应用" pos:[25,435] width:380 height:24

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

    fn setEdgeSelectionByIds obj ids =
    (
        local ba = #{}
        for id in ids do ba[id] = true
        if classOf obj == Editable_Poly then
            polyop.setEdgeSelection obj ba
        else if classOf obj == Editable_mesh then
            setEdgeSelection obj ba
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
            refData = #(obj.name, edgeData)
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
            local ids = if rdoApplyMode.state == 1 then getAllEdgeIds workingObj else getSelectedEdgeIds sourceObj
            local result = #()
            for id in ids do
            (
                local edgeData = getEdgeDataById workingObj id
                if isSameDirection edgeData refEdge spnAngle.value spnMinLength.value do append result edgeData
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

    fn addAnchoredLengthTarget targets anchorIdx moveIdx anchorP moveP targetLength =
    (
        local moveDir = normalizeSafe (moveP - anchorP)
        if moveDir != undefined do addTarget targets moveIdx (anchorP + (moveDir * targetLength))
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
            for edgeData in candidates do
            (
                local v1 = edgeData[2]
                local v2 = edgeData[3]
                local p1 = edgeData[4]
                local p2 = edgeData[5]
                local dir = edgeData[7]
                if dir != undefined do
                (
                    local highIdx = if p1.z >= p2.z then v1 else v2
                    local lowIdx = if p1.z >= p2.z then v2 else v1
                    local highP = if p1.z >= p2.z then p1 else p2
                    local lowP = if p1.z >= p2.z then p2 else p1
                    local d1 = xyDistanceFromCenter p1 center
                    local d2 = xyDistanceFromCenter p2 center
                    local outerIdx = if d1 >= d2 then v1 else v2
                    local innerIdx = if d1 >= d2 then v2 else v1
                    local outerP = if d1 >= d2 then p1 else p2
                    local innerP = if d1 >= d2 then p2 else p1
                    local lowDir = normalizeSafe (lowP - highP)
                    local highDir = normalizeSafe (highP - lowP)

                    if fixedMode == 1 then
                    (
                        if useHorizontalWidthMode then
                            addAnchoredLengthTarget targets outerIdx innerIdx outerP innerP targetLength
                        else if lowDir != undefined then
                            addTarget targets lowIdx (highP + (lowDir * targetLength))
                    )
                    else if fixedMode == 2 then
                    (
                        addAnchoredLengthTarget targets outerIdx innerIdx outerP innerP targetLength
                    )
                    else if fixedMode == 3 then
                    (
                        addAnchoredLengthTarget targets innerIdx outerIdx innerP outerP targetLength
                    )
                    else if fixedMode == 4 and lowDir != undefined then
                    (
                        addTarget targets lowIdx (highP + (lowDir * targetLength))
                    )
                    else if fixedMode == 5 and highDir != undefined then
                    (
                        addTarget targets highIdx (lowP + (highDir * targetLength))
                    )
                    else if fixedMode == 6 then
                    (
                        local center = (p1 + p2) / 2.0
                        local p1Dir = normalizeSafe (p1 - center)
                        local p2Dir = normalizeSafe (p2 - center)
                        if p1Dir != undefined do addTarget targets v1 (center + (p1Dir * (targetLength / 2.0)))
                        if p2Dir != undefined do addTarget targets v2 (center + (p2Dir * (targetLength / 2.0)))
                    )
                )
            )

            for item in targets do
            (
                local avgWorld = item[2] / item[3]
                setWorldPos obj item[1] avgWorld
            )
            update obj
            true
        )
    )

    on btnReadRef pressed do
    (
        if selection.count != 1 then
        (
            messageBox "请先选择一个 Editable Poly / Editable Mesh 模型，并在 Edge 子对象里选中 1 条参考边。" title:"侧墙参考边统一"
        )
        else
        (
            local obj = selection[1]
            if readReference obj then
            (
                local c = collectCandidateEdges obj
                if c.count == 0 do lblCandidates.text = "候选边：0（请用测试复制件或调大方向容差）"
                format "已读取参考边：%，%。\n" obj.name lblRef2.text
            )
            else
            (
                messageBox "读取失败：请进入 Edge 子对象模式，并且只选中 1 条参考边。带修改器对象请确认选中的是 Edit Poly 修改器里的边。" title:"侧墙参考边统一"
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
            messageBox "请先选择一个侧墙模型。" title:"侧墙参考边统一"
        )
        else if refData == undefined then
        (
            messageBox "请先点击“读取当前选中参考边”。" title:"侧墙参考边统一"
        )
        else
        (
            local obj = selection[1]
            if chkTestCopy.checked then
            (
                local sourceEdgeIds = getSelectedEdgeIds obj
                local testObj = if isDirectEditableMesh obj then copy obj name:(uniqueName "__SideWallEdgeTest_DeleteMe") else convertCopyToEditablePoly obj (uniqueName "__SideWallEdgeTest_DeleteMe")
                if sourceEdgeIds.count > 0 do setEdgeSelectionByIds testObj sourceEdgeIds
                select testObj
                undo "侧墙参考边统一测试复制件" on
                (
                    if not applyReferenceLength testObj spnTargetLength.value rdoFixed.state do
                        messageBox "测试复制件应用失败：候选边为 0。请检查参考边、方向容差、最小长度比例，或切换为只处理当前选中边。" title:"侧墙参考边统一"
                )
                messageBox ("已生成测试复制件：" + testObj.name) title:"侧墙参考边统一"
            )
            else
            (
                if not isDirectEditableMesh obj then
                (
                    messageBox "当前对象带修改器或不是 Editable Poly/Mesh。为避免破坏原模型，请先保持“只生成测试复制件”验证；如果要改原模型，请手动转为 Editable Poly 后再取消测试复制件应用。" title:"侧墙参考边统一"
                )
                else
                (
                    xxRibbonWidthNormalizerLastState = #(storeState obj)
                    undo "侧墙参考边统一" on
                    (
                        if applyReferenceLength obj spnTargetLength.value rdoFixed.state then
                            format "侧墙参考边统一完成，目标长度：%。\n" spnTargetLength.value
                        else
                            messageBox "应用失败：没有找到候选边。请检查参考边、方向容差、最小长度比例，或切换为只处理当前选中边。" title:"侧墙参考边统一"
                    )
                )
            )
        )
    )

    on btnRestore pressed do
    (
        if xxRibbonWidthNormalizerLastState.count == 0 then
        (
            messageBox "当前会话没有可恢复的上一次应用结果。" title:"侧墙参考边统一"
        )
        else
        (
            undo "恢复侧墙参考边统一" on
            (
                for stateData in xxRibbonWidthNormalizerLastState do restoreState stateData
            )
        )
    )
)

createDialog xxRibbonWidthNormalizerRollout
