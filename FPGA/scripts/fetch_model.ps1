param([string]$Destination = "artifacts/model")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root $Destination
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$base = "https://huggingface.co/karpathy/tinyllamas/resolve/main/stories260K"
$expected = @{
  "stories260K.bin" = "b0a507e7ad0f626624f17112325e66691f9076d622e1d3274d103d00299f2696"
  "tok512.bin" = "037cb335abb25d1fa9e8ecae30ed2a3a8ace9302862ebcdc05d51a6bbb10c312"
  "tok512.model" = "dfff07d929db979913f166ec94a6f5ecad4c70cfed8eb5c9cbe7e464455e46f5"
}
foreach ($name in $expected.Keys) {
  $path = Join-Path $dest $name
  Invoke-WebRequest -Uri "$base/$name" -OutFile $path
  $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
  if ($actual -ne $expected[$name]) { throw "SHA-256 mismatch for ${name}: $actual" }
}
Write-Host "MODEL_FETCH_PASS $dest"
