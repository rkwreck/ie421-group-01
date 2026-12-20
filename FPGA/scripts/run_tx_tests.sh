#!/usr/bin/env bash
# Open-source (Verilator) regression for the transmit path. XSim via
# run_tests.ps1 remains the reference flow; this runs on Linux/macOS and in CI.
#   scripts/run_tx_tests.sh            framer (many seeds) + formatter->framer chain
#   scripts/run_tx_tests.sh --system   also the real-core end-to-end test
#                                      (needs third_party/tiny-llm-fpga fetched and patched)
# Env: SEEDS (default 50), BUILD_DIR (default build/verilator).
set -euo pipefail
cd "$(dirname "$0")/.."
SEEDS=${SEEDS:-50}
BUILD=${BUILD_DIR:-build/verilator}
mkdir -p "$BUILD"
command -v verilator >/dev/null || { echo "verilator not found" >&2; exit 1; }

build() {  # build <top> [verilator flags/sources...]
  local top=$1; shift
  verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Mdir "$BUILD/$top" \
    --top-module "$top" -o sim "$@" > "$BUILD/$top.build.log" 2>&1 \
    || { tail -40 "$BUILD/$top.build.log"; exit 1; }
}

check() {  # check <top> <seed>
  local log="$BUILD/$1.seed$2.log"
  "$BUILD/$1/sim" "+verilator+seed+$2" > "$log" 2>&1 || true
  grep -q "TEST_PASS" "$log" || { echo "FAIL $1 seed=$2"; tail -20 "$log"; exit 1; }
}

echo "LINT eth_ipv4_tx_framer"
verilator --lint-only -Wall rtl/eth_ipv4_tx_framer.sv

echo "CHECK fixtures reproducible"
tmp=$(mktemp -d); cp -r fixtures/generated "$tmp/before"
python3 scripts/generate_assets.py --eth-only > /dev/null
diff -r "$tmp/before" fixtures/generated > /dev/null || { echo "eth fixtures changed; commit the regenerated files"; exit 1; }
rm -rf "$tmp"

build tb_eth_ipv4_tx_framer rtl/eth_ipv4_tx_framer.sv tb/tb_eth_ipv4_tx_framer.sv
build tb_tx_chain rtl/smartnic_pkg.sv rtl/udp_formatter.sv rtl/eth_ipv4_tx_framer.sv tb/tb_tx_chain.sv
build tb_udp_formatter rtl/smartnic_pkg.sv rtl/udp_formatter.sv tb/tb_udp_formatter.sv
check tb_udp_formatter 1
for seed in $(seq 1 "$SEEDS"); do
  check tb_eth_ipv4_tx_framer "$seed"
  check tb_tx_chain "$seed"
done
echo "PASS tb_eth_ipv4_tx_framer, tb_tx_chain x $SEEDS seeds; tb_udp_formatter"

if [[ "${1:-}" == "--system" ]]; then
  U=third_party/tiny-llm-fpga/rtl
  [[ -f $U/llm_top.v ]] || { echo "Run scripts/fetch_upstream.ps1 (or equivalent) first" >&2; exit 1; }
  UP=($U/attn_half.v $U/attn_head.v $U/attn_unit.v $U/ffn_gate.v $U/ffn_half.v $U/head_unit.v
      $U/linear_unit.v $U/llm_top.v $U/matvec_unit.v $U/residual_add.v $U/rmsnorm_unit.v
      $U/rope_unit.v $U/weight_store.v)
  PR=(rtl/smartnic_pkg.sv rtl/cme_sbe_decoder.sv rtl/market_data_fifo.sv rtl/restricted_tokenizer.sv
      rtl/llm_stream_wrapper.sv rtl/restricted_detokenizer.sv rtl/udp_formatter.sv
      rtl/inference_scheduler.sv rtl/smartnic_processing_top.sv rtl/eth_ipv4_tx_framer.sv
      rtl/smartnic_eth_top.sv)
  # restricted_tokenizer.sv mixes blocking/non-blocking writes to one signal; XSim accepts it.
  build tb_smartnic_eth_real -Wno-BLKANDNBLK "${UP[@]}" "${PR[@]}" tb/tb_smartnic_eth_real.sv
  check tb_smartnic_eth_real 1
  grep ETH_FRAME "$BUILD/tb_smartnic_eth_real.seed1.log"
  echo "PASS tb_smartnic_eth_real"
fi
echo "TX_REGRESSION_PASS"
