param([string]$Output = (Join-Path $PSScriptRoot 'ArvelaBIM_Connector.rbz'))

$sourceRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$rootFile = Join-Path $sourceRoot 'ArvelaBIM.rb'
$extensionDir = Join-Path $sourceRoot 'arvela_bim'
if (-not (Test-Path -LiteralPath $rootFile) -or -not (Test-Path -LiteralPath $extensionDir)) {
    throw 'SketchUp extension sources are missing.'
}
$outputPath = [System.IO.Path]::GetFullPath($Output)
if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::Open($outputPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $rootFile, 'ArvelaBIM.rb') | Out-Null
    Get-ChildItem -LiteralPath $extensionDir -File | ForEach-Object {
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $_.FullName, ('arvela_bim/' + $_.Name)) | Out-Null
    }
}
finally { $zip.Dispose() }
Write-Output $outputPath
