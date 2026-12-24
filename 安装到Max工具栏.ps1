param(
    [string]$MaxProfile = (Join-Path $env:LOCALAPPDATA 'Autodesk\3dsMax\2022 - 64bit\CHS')
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false, $true)
$startup = Join-Path $MaxProfile 'scripts\startup'
$registryPath = Join-Path $startup 'XxTools_QtToolbar\registry.json'
foreach ($required in @('XxTools_QtToolbar.py', 'XxTools_QtToolbar_Startup.ms', 'XxTools_QtToolbar\registry.json')) {
    if (-not (Test-Path -LiteralPath (Join-Path $startup $required) -PathType Leaf)) {
        throw "缺少已安装的顶部图标工具：$required"
    }
}
# 此处仅更新 Qt 工具栏独立注册表，不写 Max 退出时保存的 CUI 工作区。
# 已打开的工具栏保留当前状态，下次启动读取新注册项。
$files = @('楼梯与路径建模工具箱.ms','楼梯逐级抬高工具.ms','样条线匹配楼梯高度工具.ms','侧墙等宽校正工具.ms','沿路径排队工具.ms')
$copies = @()
foreach ($name in $files) {
    $copies += @{Source=(Join-Path $PSScriptRoot "scripts\$name"); Target=(Join-Path $MaxProfile "scripts\XxStairPathTools\$name")}
}
$copies += @{Source=(Join-Path $PSScriptRoot 'scripts\XxTools_StairPathModeling.mcr'); Target=(Join-Path $MaxProfile 'usermacros\XxTools_StairPathModeling.mcr')}
$copies += @{Source=(Join-Path $PSScriptRoot 'assets\stair_path.svg'); Target=(Join-Path $startup 'XxTools_QtToolbar\stair_path.svg')}
foreach ($item in $copies) {
    if (-not (Test-Path -LiteralPath $item.Source -PathType Leaf)) { throw "缺少源文件：$($item.Source)" }
}
$original = [IO.File]::ReadAllBytes($registryPath)
$registryText = $utf8.GetString($original).TrimStart([char]0xFEFF)
$rows = @($registryText | ConvertFrom-Json)
$oldOther = @($rows | Where-Object { -not ($_.category -eq 'XxTools' -and $_.macro -eq 'XxTools_StairPathModeling') })
$entry = [pscustomobject][ordered]@{category='XxTools'; macro='XxTools_StairPathModeling'; label='楼梯与路径建模'; icon='stair_path.svg'}
$found = $false
$updated = @(foreach ($row in $rows) {
    if ($row.category -eq $entry.category -and $row.macro -eq $entry.macro) {
        if (-not $found) { $entry; $found=$true }
    } else { $row }
})
if (-not $found) { $updated += $entry }
foreach ($item in $copies) {
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($item.Target))
    if (-not (Test-Path -LiteralPath $item.Target) -or (Get-FileHash -LiteralPath $item.Source).Hash -ne (Get-FileHash -LiteralPath $item.Target).Hash) {
        Copy-Item -LiteralPath $item.Source -Destination $item.Target -Force
    }
    if ((Get-FileHash -LiteralPath $item.Source).Hash -ne (Get-FileHash -LiteralPath $item.Target).Hash) { throw "部署校验失败：$($item.Target)" }
}
# 写前确认没有其他安装任务改动注册表；不覆盖并发更新。
if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($registryPath)) -ne [Convert]::ToBase64String($original)) { throw '工具栏注册表已被其他任务更改，请重新执行安装。' }
$json = ConvertTo-Json -InputObject $updated -Depth 20
if ($json -ne $registryText) {
    $outputEncoding = New-Object System.Text.UTF8Encoding(($original.Length -ge 3 -and $original[0] -eq 239 -and $original[1] -eq 187 -and $original[2] -eq 191))
    [IO.File]::WriteAllText($registryPath, $json, $outputEncoding)
}
$actual = @([IO.File]::ReadAllText($registryPath, $utf8) | ConvertFrom-Json)
$actualOther = @($actual | Where-Object { -not ($_.category -eq $entry.category -and $_.macro -eq $entry.macro) })
if ((ConvertTo-Json -InputObject $oldOther -Depth 20 -Compress) -ne (ConvertTo-Json -InputObject $actualOther -Depth 20 -Compress)) { throw '原有工具栏项校验失败。' }
if (@($actual | Where-Object { $_.category -eq $entry.category -and $_.macro -eq $entry.macro }).Count -ne 1) { throw '注册项数量不正确。' }
"安装文件校验通过：$($copies.Count) 个；原有按钮：$($oldOther.Count) 个；新增入口：楼梯与路径建模。等待启动 Max 验收。"
