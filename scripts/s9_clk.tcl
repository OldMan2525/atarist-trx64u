# S9 timing diagnosis (Opus): is st_timing.xdc's clock group applied, and what is left once it is?
# Usage: vivado -mode batch -source scripts/s9_clk.tcl -tclargs <build dir> <out file> [dcp name, default routed_pass1.dcp]
# Writes short lines to <out file> (paste back `head -80` of it). Changes nothing on disk except <out file>*.
set bdir [lindex $argv 0]; set out [lindex $argv 1]
set dcp routed_pass1.dcp
if {[llength $argv] > 2} { set dcp [lindex $argv 2] }
open_checkpoint $bdir/$dcp
set fh [open $out w]
proc say {s} { global fh; puts $fh [string range $s 0 220]; flush $fh }
proc short {s} { regsub -all {l2/st/} $s {} s; regsub -all {machine/} $s {m/} s; return $s }
proc tops {tag paths} {
  foreach p $paths {
    if {[catch {say [format "%s %8.3f req %7.3f skew %6.3f lvl %2d | %s -> %s" $tag [get_property SLACK $p] [get_property REQUIREMENT $p] \
      [get_property SKEW $p] [get_property LOGIC_LEVELS $p] [short [get_property STARTPOINT_PIN $p]] [short [get_property ENDPOINT_PIN $p]]]} e]} { say "$tag (format error: $e)" }
  }
}
# 1. the clock objects
if {[catch {

set c3 [get_clocks -quiet -of_objects [get_pins -quiet mmcm_ddr/CLKOUT3]]
say "clk1: mmcm_ddr/CLKOUT3 -> clocks {$c3}"
foreach c [get_clocks] { say [format "clk1: %-28s period %8.3f src %s" $c [get_property PERIOD $c] [get_property SOURCE_PINS $c]] }
set bo [get_pins -quiet -of_objects [get_cells -quiet -hier -filter {REF_NAME =~ BUFG*}] -filter {DIRECTION == OUT && NAME =~ l2/*}]
foreach p $bo { say "clk1: [short $p] carries {[get_clocks -quiet -of_objects $p]}" }
} e]} { say "section error: $e" }
# 2. how Vivado sees pll_75 <-> st_mmcm now
if {[catch {

set ui [get_clocks -quiet pll_75]; set stc [get_clocks -quiet st_mmcm]
if {[llength $ui] && [llength $stc]} {
  report_clock_interaction -delay_type max -from $ui -to $stc -file $out.int1.rpt
  set t [read [set f [open $out.int1.rpt]]]; close $f
  foreach ln [split $t "\n"] { if {[regexp {pll_75|st_mmcm} $ln]} { say "clk2: [string trim $ln]" } }
  tops "clk2 ui->st" [get_timing_paths -quiet -from $ui -to $stc -max_paths 3 -nworst 1]
  tops "clk2 st->ui" [get_timing_paths -quiet -from $stc -to $ui -max_paths 3 -nworst 1]
}
report_exceptions -ignored -file $out.ign.rpt
set t [read [set f [open $out.ign.rpt]]]; close $f
set n 0
foreach ln [split $t "\n"] { if {[regexp -nocase {clock_groups|st_timing} $ln] && $n < 10} { say "clk2 ignored: [string trim $ln]"; incr n } }
say "clk2: ignored-exception lines naming clock groups / st_timing: $n"
} e]} { say "section error: $e" }
# 3. the worst inter-clock paths now (before the experiment)
if {[catch {

foreach {a b} {sys_mmcm st_mmcm st_mmcm sys_mmcm cpu_mmcm st_mmcm st_mmcm cpu_mmcm mclk_mmcm st_mmcm st_mmcm mclk_mmcm st_mmcm pll_75} {
  set ca [get_clocks -quiet $a]; set cb [get_clocks -quiet $b]
  if {[llength $ca] && [llength $cb]} { tops "clk3 $a->$b" [get_timing_paths -quiet -from $ca -to $cb -max_paths 1 -nworst 1] }
}
} e]} { say "section error: $e" }
# 4. experiment: apply the group again on the routed design (in memory only) and see what is left
if {[catch {

if {[llength $stc]} {
  set_clock_groups -name st_async_again -asynchronous -group [get_clocks -include_generated_clocks $stc] \
    -group [remove_from_collection [all_clocks] [get_clocks -include_generated_clocks $stc]]
  set p [get_timing_paths -max_paths 1]
  say [format "clk4: after re-applying the group: overall WNS %.3f (%s -> %s)" [get_property SLACK $p] \
    [get_property STARTPOINT_CLOCK $p] [get_property ENDPOINT_CLOCK $p]]
  foreach c [get_clocks] {
    set q [get_timing_paths -quiet -from $c -to $c -max_paths 1]
    if {[llength $q] && [get_property SLACK $q] < 0.2} { say [format "clk4 intra %-14s WNS %8.3f" $c [get_property SLACK $q]] }
  }
  set q [get_timing_paths -quiet -max_paths 40 -nworst 1 -slack_lesser_than 0]
  set seen {}
  foreach p $q {
    set k "[get_property STARTPOINT_CLOCK $p]->[get_property ENDPOINT_CLOCK $p]"
    if {[get_property STARTPOINT_CLOCK $p] ne [get_property ENDPOINT_CLOCK $p] && [lsearch $seen $k] < 0} { lappend seen $k; tops "clk4 inter $k" [list $p] }
  }
}
} e]} { say "section error: $e" }
# 5. the worst paths of the three clocks that miss on their own, 8 each (distinct endpoints)
if {[catch {

foreach c {st_mmcm cpu_mmcm pix_mmcm} {
  set cc [get_clocks -quiet $c]
  if {[llength $cc]} { tops "clk5 $c" [get_timing_paths -quiet -from $cc -to $cc -max_paths 8 -nworst 1 -unique_pins] }
}
} e]} { say "section error: $e" }
# 6. the BUFGCE CE pins (S3 note)
if {[catch {

foreach p [get_pins -quiet -hier -filter {NAME =~ l2/*bg_*/CE}] {
  tops "clk6 CE" [get_timing_paths -quiet -to $p -max_paths 1]
}
} e]} { say "section error: $e" }
say "clk: done"
close $fh
