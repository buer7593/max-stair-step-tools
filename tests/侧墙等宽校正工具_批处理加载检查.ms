global xxRibbonWidthNormalizerSuppressDialog = true

local testFolder = getFilenamePath (getSourceFileName())
local scriptPath = pathConfig.convertPathToAbsolute (testFolder + @"..\scripts\侧墙等宽校正工具.ms")

fileIn scriptPath quiet:true
if ::xxSideWallEqualWidthCorrectorRollout == undefined do throw "侧墙等宽校正工具未成功定义 rollout。"

format "SIDE_WALL_EQUAL_WIDTH_CORRECTOR_BATCH_LOAD_OK\n"
quitMAX #noPrompt
