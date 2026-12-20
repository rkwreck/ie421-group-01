set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
set report_dir [file join $root vivado_agentic_ai_reports rtl-lint]
file mkdir $report_dir
set report_file [file join $report_dir linter.rpt]
set rx_report_file [file join $report_dir rx_linter.rpt]
set tx_report_file [file join $report_dir tx_linter.rpt]

set requested_part xcu55c-fsvh2892-2L-e
if {[llength [get_parts $requested_part]] != 1} {
  error "Required Alveo U55C part $requested_part is not installed; candidates: [get_parts *xcu55c*]"
}

set upstream [list \
  third_party/tiny-llm-fpga/rtl/attn_half.v \
  third_party/tiny-llm-fpga/rtl/attn_head.v \
  third_party/tiny-llm-fpga/rtl/attn_unit.v \
  third_party/tiny-llm-fpga/rtl/ffn_gate.v \
  third_party/tiny-llm-fpga/rtl/ffn_half.v \
  third_party/tiny-llm-fpga/rtl/head_unit.v \
  third_party/tiny-llm-fpga/rtl/linear_unit.v \
  third_party/tiny-llm-fpga/rtl/llm_top.v \
  third_party/tiny-llm-fpga/rtl/matvec_unit.v \
  third_party/tiny-llm-fpga/rtl/residual_add.v \
  third_party/tiny-llm-fpga/rtl/rmsnorm_unit.v \
  third_party/tiny-llm-fpga/rtl/rope_unit.v \
  third_party/tiny-llm-fpga/rtl/weight_store.v]
set project_rtl [list \
  rtl/smartnic_pkg.sv rtl/cme_sbe_decoder.sv rtl/market_data_fifo.sv \
  rtl/restricted_tokenizer.sv rtl/llm_stream_wrapper.sv \
  rtl/restricted_detokenizer.sv rtl/udp_formatter.sv \
  rtl/inference_scheduler.sv rtl/smartnic_processing_top.sv]
set rx_rtl [list \
  rtl/rx_frame_buffer.sv rtl/ethernet_parser.sv rtl/ipv4_parser.sv \
  rtl/udp_parser.sv rtl/smartnic_rx_top.sv rtl/smartnic_rx_processing_top.sv]
set tx_rtl [list rtl/eth_ipv4_tx_framer.sv rtl/smartnic_eth_top.sv]

read_verilog $upstream
read_verilog -sv [concat $project_rtl $rx_rtl $tx_rtl]
puts "LINT_CONFIG Vivado=[version -short] part=$requested_part top=smartnic_rx_top"
synth_design -top smartnic_rx_top -part $requested_part -lint -file $rx_report_file
if {![file exists $rx_report_file] || [file size $rx_report_file] == 0} {
  error "RX lint report missing or empty: $rx_report_file"
}
puts "LINT_REPORT $rx_report_file bytes=[file size $rx_report_file]"
puts "LINT_CONFIG Vivado=[version -short] part=$requested_part top=smartnic_eth_top"
synth_design -top smartnic_eth_top -part $requested_part -lint -file $tx_report_file
if {![file exists $tx_report_file] || [file size $tx_report_file] == 0} {
  error "TX lint report missing or empty: $tx_report_file"
}
puts "LINT_REPORT $tx_report_file bytes=[file size $tx_report_file]"
puts "LINT_CONFIG Vivado=[version -short] part=$requested_part top=smartnic_rx_processing_top"
synth_design -top smartnic_rx_processing_top -part $requested_part -lint -file $report_file
if {![file exists $report_file] || [file size $report_file] == 0} {
  error "Lint report missing or empty: $report_file"
}
puts "LINT_REPORT $report_file bytes=[file size $report_file]"
