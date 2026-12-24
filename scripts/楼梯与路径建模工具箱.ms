-- 只打开工具入口；实际建模仍由各工具内的应用按钮触发。
global XxStairPathLauncher
global XxStairPathScriptRoot = getFilenamePath (getSourceFileName())
try (destroyDialog XxStairPathLauncher) catch ()

rollout XxStairPathLauncher "楼梯与路径建模" width:280 height:198
(
    fn openTool filename =
    (
        local scriptPath = XxStairPathScriptRoot + filename
        try
        (
            if not (doesFileExist scriptPath) do throw ("找不到工具文件：\n" + scriptPath)
            fileIn scriptPath quiet:true
        )
        catch (messageBox (getCurrentException() as string) title:"楼梯与路径建模")
    )
    button btnStairs "楼梯逐级抬高" pos:[16,16] width:248 height:32
    button btnHeight "样条线匹配楼梯高度" pos:[16,58] width:248 height:32
    button btnWall "侧墙等宽校正" pos:[16,100] width:248 height:32
    button btnPath "沿路径排队" pos:[16,142] width:248 height:32
    on btnStairs pressed do openTool "楼梯逐级抬高工具.ms"
    on btnHeight pressed do openTool "样条线匹配楼梯高度工具.ms"
    on btnWall pressed do openTool "侧墙等宽校正工具.ms"
    on btnPath pressed do openTool "沿路径排队工具.ms"
)
createDialog XxStairPathLauncher
