/*
  Max 楼梯逐级抬高工具 - 中文版
  用法：
  1. 选中已经排好的楼梯片、踏步片或履带片。
  2. 在 Max 中执行：脚本 > 运行脚本...
  3. 弧形楼梯建议拾取一个轴心在楼梯圆心的物体，或使用名为 StairCenter 的物体。
  4. 设置“每级高度”，点击“应用到当前选择”。
*/

try (destroyDialog ::xxStairStepRiserCNRollout) catch()

global xxStairStepRiserCNLastState = #()

rollout xxStairStepRiserCNRollout "楼梯逐级抬高工具" width:340 height:375
(
    local pickedCenter = undefined

    groupBox grpSort "排序方式" pos:[10,10] width:320 height:160
    radioButtons rdoSort "" labels:#("按圆心角度", "按 X 坐标", "按 Y 坐标", "按名称", "按当前选择顺序") columns:1 pos:[25,32] default:1
    pickButton btnPickCenter "拾取圆心物体/轴心" pos:[175,36] width:145 height:28 autoDisplay:true
    label lblCenter "圆心：拾取物体轴心 / StairCenter / 选择平均中心" pos:[25,137] width:290 height:18

    groupBox grpHeight "高度设置" pos:[10,180] width:320 height:95
    spinner spnHeight "每级高度：" pos:[25,205] width:210 range:[-100000,100000,15.0] type:#worldUnits fieldwidth:80
    checkbox chkKeepBase "保留当前最低 Z 作为起点" pos:[25,235] checked:true
    checkbox chkReverse "反向排序" pos:[25,255] checked:false

    button btnApply "应用到当前选择" pos:[25,295] width:290 height:32
    button btnRestore "恢复上一次应用" pos:[25,335] width:290 height:24

    fn nodeIsValid n =
    (
        try (isValidNode n) catch (false)
    )

    fn getObjectCenter obj =
    (
        local bb = try (nodeGetBoundingBox obj (matrix3 1)) catch (undefined)
        if bb == undefined then obj.pos else ((bb[1] + bb[2]) / 2.0)
    )

    fn getSelectionAverageCenter objs =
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
                lblCenter.text = "圆心：当前选择平均中心"
                getSelectionAverageCenter objs
            )
        )
    )

    fn sortPairCompare a b =
    (
        if a[2] < b[2] then -1 else if a[2] > b[2] then 1 else 0
    )

    fn getOrderedObjects objs sortMode reverseOrder =
    (
        local ordered = #()

        case sortMode of
        (
            1:
            (
                local centerPos = getCenterPos objs
                local pairs = for obj in objs collect #(obj, atan2 ((getObjectCenter obj).y - centerPos.y) ((getObjectCenter obj).x - centerPos.x))
                qsort pairs sortPairCompare
                ordered = for pair in pairs collect pair[1]
            )
            2:
            (
                local pairs = for obj in objs collect #(obj, obj.pos.x)
                qsort pairs sortPairCompare
                ordered = for pair in pairs collect pair[1]
            )
            3:
            (
                local pairs = for obj in objs collect #(obj, obj.pos.y)
                qsort pairs sortPairCompare
                ordered = for pair in pairs collect pair[1]
            )
            4:
            (
                local pairs = for obj in objs collect #(obj, obj.name)
                qsort pairs sortPairCompare
                ordered = for pair in pairs collect pair[1]
            )
            default:
            (
                ordered = objs
            )
        )

        if reverseOrder then ordered = for i = ordered.count to 1 by -1 collect ordered[i]
        ordered
    )

    fn getBaseZ objs =
    (
        local z = objs[1].pos.z
        for obj in objs do if obj.pos.z < z do z = obj.pos.z
        z
    )

    on btnPickCenter picked obj do
    (
        pickedCenter = obj
        if nodeIsValid pickedCenter then lblCenter.text = "圆心轴心：" + pickedCenter.name
    )

    on btnApply pressed do
    (
        local objs = selection as array

        if objs.count < 2 then
        (
            messageBox "请先至少选择两个楼梯片。" title:"楼梯逐级抬高工具"
        )
        else
        (
            local ordered = getOrderedObjects objs rdoSort.state chkReverse.checked
            local baseZ = if chkKeepBase.checked then getBaseZ ordered else 0.0
            local stepHeight = spnHeight.value

            xxStairStepRiserCNLastState = for obj in ordered collect #(obj, obj.pos)

            undo "楼梯逐级抬高" on
            (
                for i = 1 to ordered.count do
                (
                    local p = ordered[i].pos
                    p.z = baseZ + ((i - 1) * stepHeight)
                    ordered[i].pos = p
                )
            )

            format "楼梯逐级抬高：处理 % 个物体，每级高度：%\n" ordered.count stepHeight
        )
    )

    on btnRestore pressed do
    (
        if xxStairStepRiserCNLastState.count == 0 then
        (
            messageBox "当前会话还没有可恢复的上一次结果。" title:"楼梯逐级抬高工具"
        )
        else
        (
            undo "恢复楼梯逐级抬高" on
            (
                for item in xxStairStepRiserCNLastState do
                (
                    if nodeIsValid item[1] do item[1].pos = item[2]
                )
            )
        )
    )
)

createDialog xxStairStepRiserCNRollout
