# Keep Flutter's Linux plugin links out of this Windows-only build.
$env:FLUTTER_LINUX = 'false'
$env:FLUTTER_WINDOWS = 'false'
if (!(Test-Path '.dart_tool/package_config.json') -or !(Test-Path '.flutter-plugins-dependencies')) {
    flutter pub get --enforce-lockfile
}
$env:FLUTTER_WINDOWS = 'true'
# NTFS junctions work without Developer Mode, including a Pub cache on another drive.
$links = 'windows/flutter/ephemeral/.plugin_symlinks'
[IO.Directory]::CreateDirectory((Join-Path (Get-Location) $links)) | Out-Null
$plugins = (Get-Content -LiteralPath '.flutter-plugins-dependencies' -Raw | ConvertFrom-Json).plugins.windows
foreach ($plugin in $plugins) {
    if ($plugin.name -notmatch '\A[a-zA-Z0-9_]+\z') { throw 'Invalid plugin name.' }
    $link = Join-Path $links $plugin.name
    $target = (Resolve-Path -LiteralPath $plugin.path).Path
    $old = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if ($old) {
        if ($old.LinkType -notin 'Junction','SymbolicLink') { throw "Expected a plugin link at $link." }
        if ($old.Target.TrimEnd('\') -eq $target.TrimEnd('\')) { continue }
        Remove-Item -LiteralPath $link -Force
    }
    New-Item -ItemType Junction -Path $link -Target $target | Out-Null
}
