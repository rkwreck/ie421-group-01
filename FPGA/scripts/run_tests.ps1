param(
  [ValidateSet("unit", "rx", "mock", "rxmock", "real", "rxreal", "upstream", "lint", "all")]
  [string]$Mode = "unit",
  [string]$VivadoBin = "C:\AMDDesignTools\2025.2.1\Vivado\bin",
  [string]$Python = "C:\AMDDesignTools\2025.2.1\tps\win64\python-3.13.0\python.exe"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$xvlog = Join-Path $VivadoBin "xvlog.bat"
$xelab = Join-Path $VivadoBin "xelab.bat"
$xsim = Join-Path $VivadoBin "xsim.bat"
$vivado = Join-Path $VivadoBin "vivado.bat"
foreach ($tool in @($xvlog, $xelab, $xsim, $vivado, $Python)) {
  if (-not (Test-Path -LiteralPath $tool)) { throw "Required tool not found: $tool" }
}

$evidence = Join-Path $root "results/evidence"
New-Item -ItemType Directory -Force -Path $evidence | Out-Null

$upstream = @(
  "third_party/tiny-llm-fpga/rtl/attn_half.v",
  "third_party/tiny-llm-fpga/rtl/attn_head.v",
  "third_party/tiny-llm-fpga/rtl/attn_unit.v",
  "third_party/tiny-llm-fpga/rtl/ffn_gate.v",
  "third_party/tiny-llm-fpga/rtl/ffn_half.v",
  "third_party/tiny-llm-fpga/rtl/head_unit.v",
  "third_party/tiny-llm-fpga/rtl/linear_unit.v",
  "third_party/tiny-llm-fpga/rtl/llm_top.v",
  "third_party/tiny-llm-fpga/rtl/matvec_unit.v",
  "third_party/tiny-llm-fpga/rtl/residual_add.v",
  "third_party/tiny-llm-fpga/rtl/rmsnorm_unit.v",
  "third_party/tiny-llm-fpga/rtl/rope_unit.v",
  "third_party/tiny-llm-fpga/rtl/weight_store.v"
)
$project = @(
  "rtl/smartnic_pkg.sv",
  "rtl/cme_sbe_decoder.sv",
  "rtl/market_data_fifo.sv",
  "rtl/restricted_tokenizer.sv",
  "rtl/llm_stream_wrapper.sv",
  "rtl/restricted_detokenizer.sv",
  "rtl/udp_formatter.sv",
  "rtl/inference_scheduler.sv",
  "rtl/smartnic_processing_top.sv",
  "rtl/eth_ipv4_tx_framer.sv",
  "rtl/smartnic_eth_top.sv"
)
$rx = @(
  "rtl/rx_frame_buffer.sv",
  "rtl/ethernet_parser.sv",
  "rtl/ipv4_parser.sv",
  "rtl/udp_parser.sv",
  "rtl/smartnic_rx_top.sv"
)

function Invoke-Checked([string]$Label, [scriptblock]$Command) {
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "$Label failed with exit code $LASTEXITCODE" }
}

function Invoke-Xsim([string]$Top, [string[]]$Sources) {
  $snapshot = "snap_$Top"
  $log = Join-Path $evidence "$Top.log"
  Write-Host "RUN $Top"
  Invoke-Checked "xvlog $Top" { & $xvlog -sv @Sources }
  Invoke-Checked "xelab $Top" { & $xelab $Top -s $snapshot }
  Invoke-Checked "xsim $Top" { & $xsim $snapshot -runall -log $log }
  if (Select-String -Quiet -LiteralPath $log -Pattern '^\s*(Fatal:|ERROR:)') {
    throw "$Top reported a simulation failure; inspect $log"
  }
  if (-not (Select-String -Quiet -LiteralPath $log -Pattern "^TEST_PASS\b")) {
    throw "$Top completed without a TEST_PASS marker; inspect $log"
  }
  Write-Host "PASS $Top ($log)"
}

function Invoke-Assets {
  Invoke-Checked "asset generation" { & $Python scripts/generate_assets.py }
  Invoke-Checked "independent model reference" { & $Python scripts/model_reference.py }
}

function Invoke-RxAssets {
  Invoke-Checked "independent RX vector generation" { & $Python scripts/generate_rx_vectors.py }
}

function Invoke-Rx {
  Invoke-Xsim "tb_rx_parsers" @("rtl/ethernet_parser.sv", "rtl/ipv4_parser.sv", "rtl/udp_parser.sv", "tb/tb_rx_parsers.sv")
  Invoke-Xsim "tb_smartnic_rx_top" ($rx + @("tb/tb_smartnic_rx_top.sv"))
}

function Invoke-Unit {
  Invoke-Xsim "tb_market_data_fifo" @("rtl/smartnic_pkg.sv", "rtl/market_data_fifo.sv", "tb/tb_market_data_fifo.sv")
  Invoke-Xsim "tb_restricted_tokenizer" @("rtl/smartnic_pkg.sv", "rtl/restricted_tokenizer.sv", "tb/tb_restricted_tokenizer.sv")
  Invoke-Xsim "tb_udp_formatter" @("rtl/smartnic_pkg.sv", "rtl/udp_formatter.sv", "tb/tb_udp_formatter.sv")
  Invoke-Xsim "tb_cme_sbe_decoder" @("rtl/smartnic_pkg.sv", "rtl/cme_sbe_decoder.sv", "tb/tb_cme_sbe_decoder.sv")
  Invoke-Xsim "tb_eth_ipv4_tx_framer" @("rtl/eth_ipv4_tx_framer.sv", "tb/tb_eth_ipv4_tx_framer.sv")
  Invoke-Xsim "tb_tx_chain" @("rtl/smartnic_pkg.sv", "rtl/udp_formatter.sv", "rtl/eth_ipv4_tx_framer.sv", "tb/tb_tx_chain.sv")
}

function Invoke-Mock {
  Invoke-Xsim "tb_smartnic_processing_mock" ($upstream + $project + @("tb/tb_smartnic_processing_mock.sv"))
}

function Invoke-RxMock {
  Invoke-Xsim "tb_smartnic_rx_processing_mock" ($upstream + $project + $rx + @("rtl/smartnic_rx_processing_top.sv", "tb/tb_smartnic_rx_processing_mock.sv"))
}

function Invoke-Real {
  Invoke-Xsim "tb_llm_stream_wrapper_real" ($upstream + $project + @("tb/tb_llm_stream_wrapper_real.sv"))
  Invoke-Xsim "tb_smartnic_processing_real" ($upstream + $project + @("tb/tb_smartnic_processing_real.sv"))
  Invoke-Xsim "tb_smartnic_eth_real" ($upstream + $project + @("tb/tb_smartnic_eth_real.sv"))
}

function Invoke-RxReal {
  Invoke-Xsim "tb_smartnic_rx_processing_real" ($upstream + $project + $rx + @("rtl/smartnic_rx_processing_top.sv", "tb/tb_smartnic_rx_processing_real.sv"))
}

function Invoke-Upstream {
  Invoke-Xsim "tb_llm_top" ($upstream + @("third_party/tiny-llm-fpga/tb/tb_llm_top.v"))
}

function Invoke-Lint {
  Invoke-Checked "Vivado RTL lint" { & $vivado -mode batch -source scripts/lint.tcl -nojournal -log (Join-Path $evidence "vivado_lint.log") }
  if (-not (Test-Path -LiteralPath "vivado_agentic_ai_reports/rtl-lint/linter.rpt")) {
    throw "Vivado did not create the lint report"
  }
}

if ($Mode -ne "rx" -and -not (Test-Path -LiteralPath "third_party/tiny-llm-fpga/rtl/llm_top.v")) {
  throw "Pinned Tiny LLM tree is missing. Run scripts/fetch_upstream.ps1 first."
}

switch ($Mode) {
  "unit"     { Invoke-Assets; Invoke-Unit }
  "rx"       { Invoke-RxAssets; Invoke-Rx }
  "mock"     { Invoke-Assets; Invoke-Mock }
  "rxmock"   { Invoke-Assets; Invoke-RxAssets; Invoke-RxMock }
  "real"     { Invoke-Assets; Invoke-Real }
  "rxreal"   { Invoke-Assets; Invoke-RxAssets; Invoke-RxReal }
  "upstream" { Invoke-Upstream }
  "lint"     { Invoke-Lint }
  "all"      { Invoke-Assets; Invoke-RxAssets; Invoke-Unit; Invoke-Rx; Invoke-Mock; Invoke-RxMock; Invoke-Real; Invoke-RxReal; Invoke-Upstream; Invoke-Lint }
}
Write-Host "REGRESSION_PASS mode=$Mode"
