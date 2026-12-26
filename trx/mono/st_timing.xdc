# The Atari ST core's clock: mmcm_ddr CLKOUT3 (34.483 MHz). The BUFG (ungated base) and the machine's BUFGCE carry this one clock object,
# so Vivado times the machine as the base clock (every machine edge is a base edge). It meets the host's other clocks only in synchronisers,
# quasi static registers and the async FIFOs inside the modules (PLAN S2-S8), like the host's own domains in pins.xdc: time none of the
# paths between them.

# The IKBD clock (PLAN S9): st_ikbd_ce's toggle flop through a BUFG (st_core bg_ik). Its high and low phases are 8 machine edges,
# at least 8 base clocks (S21; 8 or 9 of the old NCO), and every edge is a rising base edge: a generated clock of the base clock divided by 16 has the
# shortest phases (232 ns), so HD63701's rising -> falling paths get 232 ns, and the crossings to the base / machine clock are timed with
# one base period, as they really are. Defined before the clock group: -include_generated_clocks puts it into the ST group.
create_generated_clock -name st_clk2 -source [get_pins -hier -filter {NAME =~ */u_ikce/clk2_reg/C}] -divide_by 16 \
  [get_pins -hier -filter {NAME =~ */u_ikce/clk2_reg/Q}]

# ONE group on purpose: set_clock_groups with a single -group makes those clocks asynchronous to all other clocks. (The first version listed
# "all other clocks" with remove_from_collection, which XDC does not support: Vivado dropped the whole line with a CRITICAL WARNING
# [Designutils 20-1307] and timed every crossing, WNS -9.7 ns. PLAN S9.)
set_clock_groups -name st_async -asynchronous -group [get_clocks -include_generated_clocks -of_objects [get_pins mmcm_ddr/CLKOUT3]]
