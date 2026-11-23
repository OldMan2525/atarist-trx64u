# The Atari ST core's clock: mmcm_ddr CLKOUT3 (34.483 MHz). The BUFG (ungated base), the machine's BUFGCE and the IKBD's BUFGCE all carry this one
# clock object, so Vivado times the machine and the IKBD as the base clock (every edge of both is a base edge). It meets the host's other clocks
# only in synchronisers, quasi static registers and the async FIFOs inside the modules (PLAN S2-S8), like the host's own domains in pins.xdc:
# time none of the paths between them.
set st_clk [get_clocks -of_objects [get_pins mmcm_ddr/CLKOUT3]]
set_clock_groups -asynchronous -group $st_clk -group [remove_from_collection [all_clocks] $st_clk]
