# S9 (after a failed route): where is the negative slack? Reads a checkpoint of host/<build dir>/ and writes a short text for the hand-off.
# Usage: vivado -mode batch -source scripts/s9_paths.tcl -tclargs <build dir> <out file> [dcp name, default routed_pass1.dcp]
set bdir [lindex $argv 0]; set out [lindex $argv 1]
set dcp routed_pass1.dcp
if {[llength $argv] > 2} { set dcp [lindex $argv 2] }
open_checkpoint $bdir/$dcp
report_timing_summary -delay_type max -max_paths 1 -report_unconstrained -file $out.sum.rpt
report_timing -delay_type max -max_paths 3 -nworst 1 -path_type full_clock_expanded -file $out.worst.rpt
report_clock_interaction -delay_type max -file $out.inter.rpt
set fh [open $out w]
foreach f [list $out.sum.rpt $out.worst.rpt $out.inter.rpt] {
  set in [open $f]; set txt [read $in]; close $in
  puts $fh "=== $f"
  set keep 0
  foreach ln [split $txt "\n"] {
    if {[regexp {^(Intra Clock Table|Inter Clock Table|Clock Interaction)} $ln]} { set keep 22 }
    if {$keep > 0 || [regexp {^(Slack|Source:|Destination:|Data Path Delay|Requirement|Clock Path Skew|Logic Levels|Path Group|Path Type)} $ln]} { puts $fh [string range $ln 0 150]; if {$keep > 0} { incr keep -1 } }
  }
}
close $fh
