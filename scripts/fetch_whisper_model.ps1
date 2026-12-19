# Downloads a multilingual Whisper model (sherpa-onnx format) into assets\whisper.
# Run from the project folder:  powershell -ExecutionPolicy Bypass -File scripts\fetch_whisper_model.ps1
#   -Model tiny   about 40 MB download, fastest, least accurate (weak phones)
#   -Model base   default, about 160 MB, good balance
#   -Model small  about 600 MB, most accurate, needs a strong phone
param([ValidateSet('tiny', 'base', 'small')][string]$Model = 'base')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root 'assets\whisper'
$name = "sherpa-onnx-whisper-$Model"
$url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$name.tar.bz2"
$tmp = Join-Path $env:TEMP "rabta_whisper_$Model"

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $tmp | Out-Null
$archive = Join-Path $tmp "$name.tar.bz2"

Write-Host "Downloading $url"
Invoke-WebRequest -Uri $url -OutFile $archive
Write-Host 'Extracting...'
tar -xjf $archive -C $tmp
$src = Join-Path $tmp $name

New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item (Join-Path $src "$Model-encoder.int8.onnx") (Join-Path $dest 'encoder.int8.onnx') -Force
Copy-Item (Join-Path $src "$Model-decoder.int8.onnx") (Join-Path $dest 'decoder.int8.onnx') -Force
Copy-Item (Join-Path $src "$Model-tokens.txt") (Join-Path $dest 'tokens.txt') -Force
Remove-Item $tmp -Recurse -Force

Get-ChildItem $dest | Select-Object Name, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } }
Write-Host "Done. Now run: flutter pub get; flutter build apk --debug --target-platform android-arm64"
