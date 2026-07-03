/*
  Max Stair Step Riser
  Usage:
  1. Select the flat stair/tread pieces.
  2. Run this script in 3ds Max: Scripting > Run Script...
  3. Pick a center helper if sorting by angle needs an exact circle center.
     You can also create a Point helper named StairCenter.
  4. Set Step Height and click Apply To Selection.
*/

try (destroyDialog ::xxStairStepRiserRollout) catch()

global xxStairStepRiserLastState = #()

rollout xxStairStepRiserRollout "Stair Step Riser" width:320 height:360
(
    local pickedCenter = undefined

    groupBox grpSort "Order" pos:[10,10] width:300 height:150
    radioButtons rdoSort "" labels:#("Angle around center", "X position", "Y position", "Name", "Current selection") columns:1 pos:[25,30] default:1
    pickButton btnPickCenter "Pick Center Helper" pos:[170,35] width:125 height:26 autoDisplay:true
    label lblCenter "Center: picked / StairCenter / selection average" pos:[25,128] width:270 height:18

    groupBox grpHeight "Height" pos:[10,170] width:300 height:95
    spinner spnHeight "Step Height:" pos:[25,195] width:190 range:[-100000,100000,15.0] type:#worldUnits fieldwidth:80
    checkbox chkKeepBase "Keep current lowest Z as base" pos:[25,225] checked:true
    checkbox chkReverse "Reverse order" pos:[25,245] checked:false

    button btnApply "Apply To Selection" pos:[25,285] width:270 height:32
    button btnRestore "Restore Last Applied" pos:[25,325] width:270 height:24

    fn nodeIsValid n =
    (
        try (isValidNode n) catch (false)
    )

    fn getSelectionAverageCenter objs =
    (
        local c = [0,0,0]
        for obj in objs do c += obj.pos
        c / objs.count
    )

    fn getCenterPos objs =
    (
        if nodeIsValid pickedCenter then
        (
            lblCenter.text = "Center: " + pickedCenter.name
            pickedCenter.pos
        )
        else
        (
            local namedCenter = getNodeByName "StairCenter"
            if nodeIsValid namedCenter then
            (
                lblCenter.text = "Center: StairCenter"
                namedCenter.pos
            )
            else
            (
                lblCenter.text = "Center: selection average"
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
                local pairs = for obj in objs collect #(obj, atan2 (obj.pos.y - centerPos.y) (obj.pos.x - centerPos.x))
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
        if nodeIsValid pickedCenter then lblCenter.text = "Center: " + pickedCenter.name
    )

    on btnApply pressed do
    (
        local objs = selection as array

        if objs.count < 2 then
        (
            messageBox "Select at least two stair pieces first." title:"Stair Step Riser"
        )
        else
        (
            local ordered = getOrderedObjects objs rdoSort.state chkReverse.checked
            local baseZ = if chkKeepBase.checked then getBaseZ ordered else 0.0
            local stepHeight = spnHeight.value

            xxStairStepRiserLastState = for obj in ordered collect #(obj, obj.pos)

            undo "Stair Step Riser Apply" on
            (
                for i = 1 to ordered.count do
                (
                    local p = ordered[i].pos
                    p.z = baseZ + ((i - 1) * stepHeight)
                    ordered[i].pos = p
                )
            )

            format "Stair Step Riser: raised % objects, step height: %\n" ordered.count stepHeight
        )
    )

    on btnRestore pressed do
    (
        if xxStairStepRiserLastState.count == 0 then
        (
            messageBox "No previous applied state in this session." title:"Stair Step Riser"
        )
        else
        (
            undo "Stair Step Riser Restore" on
            (
                for item in xxStairStepRiserLastState do
                (
                    if nodeIsValid item[1] do item[1].pos = item[2]
                )
            )
        )
    )
)

createDialog xxStairStepRiserRollout
