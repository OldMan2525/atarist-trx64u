# PLAN S9: the Atari ST / STe as a LARGE core: one full bitstream of the XC7A50T, no partition. The flow is cores/amiga1200/mono/build_mono.tcl's:
# the host top (mono/host/top.v, the Amiga's copy plus the ST base clock, tools/mk_host.py of the atarist work repo) and the ST's layer2_atarist
# (as the module "layer2" top.v instantiates) in ONE design; pins and timing are the host's own (mono/host/*.xdc) plus mono/st_timing.xdc.
# The ST sources: cores/atarist/rtl/*.v (S3-S9: st_core, st_mem, st_pixw, ...) and the vendored MegaST in a PATCHED COPY ($::env(TRX_ST_SRC), made
# by mono/build.sh from rtl/src + rtl/megast-trx.patch). Not taken over from the Amiga's build: the 25 MHz SD of T149 (the host's own SD interface
# is used), the trx_afifo rename (the ST's FIFOs are st_afifo / st_afifo_rr).
#
# Environment (all optional, as the Amiga's):
#   TRX_BUILD     output directory under host/ (default build_mono)
#   TRX_STOP      synth | place | route (default route = also writes the bitstream)
#   TRX_FEATURES  host blocks: uci, jtag, streams (default "jtag")
#   TRX_DEFS      extra Verilog defines for the whole design, space separated
#   TRX_ST_SRC    the patched copy of cores/atarist/rtl/src (mono/build.sh sets it; unset = mono/mk_st_src.py makes it under $TRX_BUILD/st_src)
set part xc7a50tfgg484-1
set bdir build_mono
if {[info exists ::env(TRX_BUILD)] && $::env(TRX_BUILD) ne ""} { set bdir $::env(TRX_BUILD) }
set stop route
if {[info exists ::env(TRX_STOP)] && $::env(TRX_STOP) ne ""} { set stop $::env(TRX_STOP) }
set fpga_type 2
set core ../vendor/icepi
source ../tools/vivado_lib.tcl
set common ../cores/common
set hd     ../cores/atarist/mono/host
set st     ../cores/atarist
file mkdir $bdir
# S11: a build started by build_core.sh (ci/bitstream_mono.sh runs this script in Vivado directly) has no TRX_ST_SRC: make the patched copy here
# with mono/mk_st_src.py (the vivado-env image has python3, not patch). mono/build.sh still sets TRX_ST_SRC itself and then this is skipped.
if {![info exists ::env(TRX_ST_SRC)] || $::env(TRX_ST_SRC) eq ""} {
  set outd [file normalize $bdir/st_src]
  if {[catch {exec python3 -I ../cores/atarist/mono/mk_st_src.py ../cores/atarist/rtl $outd} msg]} { error "mk_st_src.py failed: $msg" }
  puts "=== S11: patched MegaST copy: $msg"
  set ::env(TRX_ST_SRC) $outd
}
set ss     $::env(TRX_ST_SRC)
set ::trx_build $bdir
set ::env(TRX_MONO) 1

# the ST's sources. MegaST (patched copy): the file list of scripts/s1_files.txt of the work repo (the sim/build.sh list); the WF1772IP VHDL is
# instantiated by wd1772_m65.v (the real-floppy path, tied off here; its logic goes away with cfg_real_floppy = 0).
set st_v [list]
foreach f {verilog/atarist_m65.sv verilog/bram_m65.v verilog/sdram_m65.v verilog/cegen_m65.v verilog/acsi_ctrl.sv verilog/viking_scale.sv
           verilog/rp5c15_m65.sv verilog/wd1772_m65.v} { lappend st_v $ss/$f }
foreach f [concat [glob $ss/AtariST_MiSTer/rtl/*.v] [glob $ss/AtariST_MiSTer/rtl/*.sv] \
           [glob $ss/AtariST_MiSTer/rtl/fx68k/*.sv] [glob $ss/AtariST_MiSTer/rtl/gstmcu/*.v] \
           [glob $ss/AtariST_MiSTer/rtl/ikbd/*.sv] [glob $ss/AtariST_MiSTer/rtl/ikbd/rom/*.v] [glob $ss/AtariST_MiSTer/rtl/ikbd/hd63701/*.v] \
           [glob $ss/AtariST_MiSTer/rtl/mfp/*.v] [glob $ss/AtariST_MiSTer/rtl/fdc1772/*.sv] [glob $ss/AtariST_MiSTer/rtl/fdc1772/*.v]] { lappend st_v $f }
set st_vhdl [list]
foreach f {CEGen usart_ctrl usart_rx usart_tx usart_top} { lappend st_vhdl $ss/AtariST_MiSTer/rtl/mfp/$f.vhd }
lappend st_vhdl $ss/AtariST_MiSTer/rtl/vol_table_array.vhd
foreach f {wf1772ip_pkg wf1772ip_am_detector wf1772ip_control wf1772ip_crc_logic wf1772ip_digital_pll wf1772ip_registers wf1772ip_transceiver wf1772ip_top_soc} {
  lappend st_vhdl $ss/vhdl/floppy/wf1772ip/$f.vhd
}
# the ST's own RTL (S3-S9)
set st_own [list $st/rtl/st_core.v $st/rtl/st_regs.v $st/rtl/st_eport.v $st/rtl/st_mem.v $st/rtl/st_ce.v $st/rtl/st_ikbd_ce.v \
  $st/rtl/ikbd_rom_ld.v $st/rtl/st_pixw.v $st/rtl/st_font5x7.v $st/rtl/st_fdd.v $st/rtl/st_afifo_rr.v $st/rtl/st_keys.v $st/rtl/st_joy.v \
  $st/rtl/st_mouse.v $st/rtl/st_audio.v $st/rtl/st_fdwp.v $st/rtl/st_vfb.v $st/rtl/st_midi.v $st/rtl/st_midi_rx.v $st/rtl/st_hdd.v $st/rtl/st_bmux.v]
puts "=== S9: [llength $st_v] MegaST Verilog files, [llength $st_vhdl] VHDL, [llength $st_own] own RTL files"

# Gideon's VHDL (the host's)
source $hd/gideon_vhdl.tcl

# Defines: the Amiga's, the host's switches from TRX_FEATURES (as the reference core derives them) and the variant's
set trx_on {jtag}
if {[info exists ::env(TRX_FEATURES)] && $::env(TRX_FEATURES) ne ""} { set trx_on [split $::env(TRX_FEATURES) ", "] }
set defs {}
if {"uci" ni $trx_on}     { lappend defs NO_UCI }
if {"jtag" ni $trx_on}    { lappend defs NO_JTAG_DBG }
if {"streams" ni $trx_on} { lappend defs NO_STREAMS }
if {[info exists ::env(TRX_DEFS)]} { foreach d $::env(TRX_DEFS) { lappend defs $d } }
set defs [lsort -unique $defs]
set synth_defs {}
foreach d $defs { lappend synth_defs -verilog_define $d }
puts "=== S9 mono: defines $defs"

create_project -in_memory -part $part
set_property target_language Verilog [current_project]
set_msg_config -id {Project 1-486} -new_severity INFO

trx_ip gt_hdmi xilinx.com:ip:gtwizard [list \
  CONFIG.identical_val_tx_line_rate {1.5} \
  CONFIG.identical_val_tx_reference_clock {150.000} \
  CONFIG.identical_val_rx_line_rate {1.5} \
  CONFIG.identical_val_rx_reference_clock {150.000} \
  CONFIG.identical_val_no_rx {true} \
  CONFIG.gt0_val {true} CONFIG.gt1_val {true} CONFIG.gt2_val {true} CONFIG.gt3_val {true} \
  CONFIG.gt0_val_tx_refclk {REFCLK0_Q0} CONFIG.gt1_val_tx_refclk {REFCLK0_Q0} \
  CONFIG.gt2_val_tx_refclk {REFCLK0_Q0} CONFIG.gt3_val_tx_refclk {REFCLK0_Q0} \
  CONFIG.gt0_val_encoding {None} CONFIG.gt0_val_tx_data_width {20} CONFIG.gt0_val_tx_int_datawidth {20} \
  CONFIG.gt0_val_txbuf_en {true} CONFIG.gt0_usesharedlogic {1} CONFIG.gt_val_drp {false} \
]

# host (the file list of host/build.tcl as in cores/amiga/mono/build_mono.tcl; every file is the core's copy in mono/host, T164 WP18: no fork of top, overlay, pix_layer,
# bling_io, hdmi_timing, cdce_mode, hdmi_modes or the encoder is left)
read_verilog -sv $hd/hdmi_gtp.v
read_verilog -sv [list {*}[glob $hd/hdmi_enc/*.sv] $hd/hdmi_enc/hdmi.v $core/hdmi/audio_sample_packet.sv $core/hdmi/audio_info_frame.sv \
  $core/hdmi/source_product_description_info_frame.sv]
read_verilog [list $hd/top.v $hd/vic_scaler.v $hd/pal_ram.v $hd/hdmi_out.v $hd/hdmi_timing.v $hd/mode_req.v $hd/cdce_mode.v $hd/tmds_rep.v $hd/mode_ctl.v $hd/c64u_keyboard.v $hd/bling_keyboard.v $hd/jtag_dbg.v $hd/ddr2_port.v $hd/ddr2_ctrl.v $hd/ddr2_lean.v $hd/cal_seq.v $hd/i2s_out.v $hd/trx_gain.v $hd/trx_tone.v $hd/portlock_clk.v $hd/esp_ctl.v $hd/ui_buttons.v \
  $hd/con_ring.v $hd/pktport_host.v $hd/app_i2c.v $hd/overlay.v $hd/usb_phy.v $common/iec_bus.v \
  $hd/cart_fill.v $common/trx_io.v $common/trx_sys.v $common/dma_win.v $hd/pix_layer.v $hd/av_rgb.v $hd/c64_text.v $common/trx_engine.v \
  $common/drv_dbg.v $hd/app_input.v $hd/rv_dbg.v $hd/bling_io.v $hd/case_leds.v $hd/reu_ddr_map.v $hd/dfx_decouple.v]
read_vhdl -library work $gvhdl
# S18 (0.3.x, as cores/amiga1200/mono/build_mono.tcl v0.3.5, T259 P6): the A/V port's foundation block (av_rgb.v instantiates it)
read_verilog [list $common/av_port.v]

# layer 2: cores/atarist/rtl/layer2_atarist.v becomes the module "layer2" that top.v instantiates (top.v passes no parameters)
set fh [open $st/rtl/layer2_atarist.v]; set txt [read $fh]; close $fh
set n [regsub {module layer2_atarist } $txt {module layer2 } txt]
if {$n != 1} { error "layer2_atarist.v: 'module layer2_atarist ' not found exactly once" }
set fh [open $bdir/layer2_mono.v w]; puts -nonewline $fh $txt; close $fh
read_verilog -sv $st_v
read_vhdl -library work $st_vhdl
read_verilog -sv $st_own
read_verilog -sv $bdir/layer2_mono.v

read_xdc $hd/ddr2_pins.xdc
read_xdc $hd/pins.xdc
read_xdc $hd/gtp_pins.xdc
read_xdc $hd/usb_pins.xdc
read_xdc ../cores/atarist/mono/avid_pins.xdc   ;# S18 (0.3.x, T259 P6): the A/V port's balls, as the A1200 (S20: our own copy, 0.3.8 has no A1200)
if {[info exists ::env(TRX_NOXDC)] && $::env(TRX_NOXDC) ne ""} { puts "=== S9 EXPERIMENT: st_timing.xdc not read" } else { read_xdc ../cores/atarist/mono/st_timing.xdc }
if {[info exists ::env(TRX_PRE)] && $::env(TRX_PRE) ne ""} { puts "=== S9 EXPERIMENT: $::env(TRX_PRE)"; eval $::env(TRX_PRE) }
set st_xtra {}
if {[info exists ::env(TRX_SYNTH_EXTRA)] && $::env(TRX_SYNTH_EXTRA) ne ""} { set st_xtra $::env(TRX_SYNTH_EXTRA); puts "=== S9 EXPERIMENT: synth_design extra args: $st_xtra" }

set incs [list $core $hd $ss/verilog $ss/AtariST_MiSTer/rtl $ss/AtariST_MiSTer/rtl/ikbd/hd63701 $ss/AtariST_MiSTer/rtl/fx68k $ss/AtariST_MiSTer/rtl/gstmcu]
synth_design -top top -part $part -generic FPGA_TYPE=$fpga_type -include_dirs $incs {*}$synth_defs {*}$st_xtra
puts "=== S9 mono: synth_design returned"
write_checkpoint -force $bdir/synth.dcp
puts "=== S9 mono: synth.dcp written"
if {[catch {report_utilization -file $bdir/utilization_synth.rpt} e]} { puts "=== S9 report_utilization failed: $e" }
if {[catch {report_utilization -hierarchical -hierarchical_depth 8 -file $bdir/utilization_hier_synth.rpt} e]} { puts "=== S9 hier report failed: $e" }
puts "=== S9 mono: synthesis done"
if {$stop eq "synth"} { return }

opt_design
opt_design -control_set_merge
write_checkpoint -force $bdir/opt.dcp
report_utilization -file $bdir/utilization_opt.rpt

proc impl_pass {place_dir} {
  place_design -directive $place_dir
  phys_opt_design -directive AggressiveExplore
  if {$::stop eq "place"} { return 1000.0 }
  route_design -directive Explore
  phys_opt_design -directive AggressiveExplore
  set p [get_timing_paths -setup -max_paths 1]
  if {[llength $p] == 0} { return 1000.0 }
  foreach d {AlternateReplication AggressiveFanoutOpt} {
    if {[get_property SLACK $p] >= 0} break
    phys_opt_design -directive $d
    set p [get_timing_paths -setup -max_paths 1]
    puts "=== post-route phys_opt $d: WNS [get_property SLACK $p] ns"
  }
  return [get_property SLACK $p]
}
# pass 1 is the C128's flat flow; then, while timing misses: the place directive of the partial (cores/amiga1200/core.toml place) and two extra directives
set wns [impl_pass ExtraTimingOpt]
puts "=== impl pass 1 (ExtraTimingOpt): WNS $wns ns"
if {$wns < 0 && $stop eq "route"} {
  write_checkpoint -force $bdir/routed_pass1.dcp
  set best $wns; set best_dcp $bdir/routed_pass1.dcp
  # main run de1061fe (T195 + T192, 2026-11-09): -0.103 ns on a path nobody touched (hout/mtim yact0 -> the HDMI audio packet CE), placement
  # noise after the board-button logic came in; two more placement directives before the run is red
  foreach dir {AltSpreadLogic_high ExtraNetDelay_high ExtraPostPlacementOpt} {
    open_checkpoint $bdir/opt.dcp
    set w [impl_pass $dir]
    puts "=== impl pass ($dir): WNS $w ns"
    if {$w > $best} { set best $w; write_checkpoint -force $bdir/routed_alt.dcp; set best_dcp $bdir/routed_alt.dcp }
    if {$best >= 0} break
  }
  open_checkpoint $best_dcp
  puts "=== kept: $best_dcp (WNS $best ns)"
}
write_checkpoint -force $bdir/routed.dcp
report_utilization -file $bdir/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 8 -file $bdir/utilization_hier.rpt
report_timing_summary -max_paths 5 -file $bdir/timing.rpt
report_route_status -file $bdir/route_status.rpt
report_design_analysis -congestion -file $bdir/congestion.rpt
puts "=== S9 mono: reports written"
if {$stop eq "route"} {
  write_bitstream -force $bdir/atarist_mono.bit
  puts "=== bitstream: $bdir/atarist_mono.bit [file size $bdir/atarist_mono.bit] bytes"
}
