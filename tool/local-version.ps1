# Local packages include both the Flutter version and its build number.
$line = (Select-String -LiteralPath "$PSScriptRoot/../pubspec.yaml" -Pattern '^version:').Line
if ($line -isnot [string] -or $line -notmatch '^version:\s*([0-9]+\.[0-9]+\.[0-9]+\+[0-9]+)\s*$') {
    throw 'pubspec.yaml 中需要唯一的三段版本号和构建号。'
}
$Matches[1]
