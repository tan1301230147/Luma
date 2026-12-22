#requires -Version 7.4
# ./scripts/push.ps1 推送已有提交。./scripts/push.ps1 '更新说明' 先提交暂存区。-All 包含全部改动。
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Position = 0)][ValidateNotNullOrWhiteSpace()][string]$Message,
    [switch]$All
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = 'tan1301230147/Luma'
$repoRoot = Split-Path -Parent $PSScriptRoot
$git = @('-C', $repoRoot)
if (!(Test-Path -LiteralPath "$repoRoot/.git") -or (git @git branch --show-current) -cne 'master') {
    throw '请在脚本所属仓库的 master 分支运行。'
}
$url = (git @git remote get-url --push --all origin) -join "`n"
if ($url -notin @("https://github.com/$repo.git", "https://github.com/$repo", "git@github.com:$repo.git")) {
    throw "origin 必须只有一个推送目标 github.com/$repo。"
}
if ($All -and !$Message) { throw '-All 需要同时提供提交说明。' }

git @git log -1 --oneline
git @git -c core.quotePath=false status --short --branch
$action = '推送到 GitHub，触发正式发布流程'
if ($Message) {
    if (!$All -and !(git @git diff --cached --name-only)) {
        throw '没有已暂存的改动。请先 git add 指定文件，或确认全部改动后使用 -All。'
    }
    $scope = if ($All) { '全部未忽略的改动' } else { '仅已暂存的改动' }
    $action = "提交$scope（$Message）并$action"
}
if (!$PSCmdlet.ShouldProcess("$repo master", $action)) { return }

if ($Message) {
    if ($All) { git @git add -A }
    git @git diff --cached --check
    git @git commit -m $Message
}

# 仅本次 HTTPS 推送沿用系统代理，保留显式设置。
if ($url.StartsWith('https:') -and !$env:HTTPS_PROXY -and !$env:ALL_PROXY -and
    !((git @git config --name-only --list) -match '^(http(\..+)?|remote\.origin)\.proxy$')) {
    $proxy = [System.Net.WebRequest]::GetSystemWebProxy().GetProxy([uri]$url)
    if ($proxy -and $proxy -ne [uri]$url) { $git += @('-c', "http.proxy=$proxy") }
}
git @git push --no-follow-tags origin refs/heads/master:refs/heads/master
Write-Host "检查与发布进度 https://github.com/$repo/actions"
