# S9 (optional, after a route): the paths the plan cares about, from host/build_mono_atarist/routed.dcp. Run by scripts/s9.sh paths.
# Usage: vivado -mode batch -source scripts/s9_paths.tcl -tclargs <build dir> <out file>
set bdir [lindex $argv 0]; set out [lindex $argv 1]
open_checkpoint $bdir/routed.dcp
set stclk [get_clocks -of_objects [get_pins mmcm_ddr/CLKOUT3]]
set ce [get_pins -quiet -hier -filter {NAME =~ *bg_st/CE || NAME =~ *bg_ik/CE}]
set fh [open $out w]
puts $fh "=== the ST clock: [get_property PERIOD $stclk] ns ([get_property NAME $stclk])"
close $fh
report_timing -to $ce -max_paths 2 -delay_type max -file $out.ce.rpt
report_timing -from $stclk -to $stclk -max_paths 10 -delay_type max -file $out.st.rpt
report_timing -from $stclk -to $stclk -max_paths 3 -delay_type min -file $out.st_hold.rpt
foreach f [list $out.ce.rpt $out.st.rpt $out.st_hold.rpt] {
  set in [open $f]; set txt [read $in]; close $in
  set fh [open $out a]
  puts $fh "=== $f"
  foreach ln [split $txt "\n"] { if {[regexp {^(Slack|Source:|Destination:|Data Path Delay|Requirement)} $ln]} { puts $fh $ln } }
  close $fh
}
