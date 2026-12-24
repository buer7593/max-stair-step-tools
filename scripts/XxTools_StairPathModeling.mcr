macroScript XxTools_StairPathModeling
    category:"XxTools"
    buttonText:"楼梯与路径建模"
    toolTip:"楼梯与路径建模：抬高、匹配高度、侧墙等宽、沿路径排队"
    autoUndoEnabled:false
(
    on execute do
    (
        local entry = (getDir #userScripts) + "\\XxStairPathTools\\楼梯与路径建模工具箱.ms"
        if doesFileExist entry then fileIn entry quiet:true
        else messageBox ("工具文件缺失，请重新安装：\n" + entry) title:"楼梯与路径建模"
    )
)
