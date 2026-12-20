param([string]$ThirdParty = "third_party")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$base = Join-Path $root $ThirdParty
New-Item -ItemType Directory -Force -Path $base | Out-Null

function Get-PinnedTree([string]$Name, [string]$Url, [string]$Commit) {
  $dest = Join-Path $base $Name
  if (-not (Test-Path -LiteralPath (Join-Path $dest ".git"))) {
    git clone $Url $dest
    if ($LASTEXITCODE -ne 0) { throw "Clone failed: $Url" }
  }
  $actual = (git -C $dest rev-parse HEAD).Trim()
  if ($actual -ne $Commit) {
    throw "$Name is at $actual, expected $Commit. Move it aside and rerun; this script will not overwrite a working tree."
  }
  Write-Host "PIN_PASS $Name $actual"
}

Get-PinnedTree "tiny-llm-fpga" "https://github.com/Sanuka-cmd-net/tiny-llm-fpga.git" "22e901e1fd60d49edd8740c1bdb4f1da6ce7d67f"
Get-PinnedTree "FastMM" "https://github.com/ziyangliu-666/FastMM.git" "2fbe69c490a917818df9f13e33f552549a1ca569"
$tiny = Join-Path $base "tiny-llm-fpga"
$patch = Join-Path $root "patches/tiny-llm-fpga-smartnic.patch"
git -C $tiny apply --check --reverse --unidiff-zero $patch 2>$null
if ($LASTEXITCODE -eq 0) {
  Write-Host "PATCH_PASS tiny-llm-fpga already patched"
} else {
  git -C $tiny apply --check --unidiff-zero $patch
  if ($LASTEXITCODE -ne 0) { throw "Tiny LLM tree is neither clean nor already patched" }
  git -C $tiny apply --unidiff-zero $patch
  if ($LASTEXITCODE -ne 0) { throw "Failed to apply Tiny LLM SmartNIC patch" }
  Write-Host "PATCH_PASS tiny-llm-fpga applied"
}

# The upstream repository hardcodes its author's C:/work checkout in several
# auxiliary benches. Normalize every Verilog source, including benches that are
# not part of the SmartNIC regression, so the fetched tree is portable.
$rewritten = 0
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
Get-ChildItem (Join-Path $tiny "rtl"),(Join-Path $tiny "tb") -File -Filter "*.v" | ForEach-Object {
  $original = [System.IO.File]::ReadAllText($_.FullName)
  $portable = $original.Replace("C:/work/llm-fpga/", "third_party/tiny-llm-fpga/")
  if ($portable -ne $original) {
    [System.IO.File]::WriteAllText($_.FullName, $portable, $utf8NoBom)
    $rewritten++
  }
}
Write-Host "PATH_PORTABILITY_PASS rewritten=$rewritten"
