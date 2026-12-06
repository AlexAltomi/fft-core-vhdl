# synth_ooc.tcl - out-of-context synthesis + implementation of fft_r2sdf (trade-off study).
# Needs rtl/fft_r2sdf.vhd (plan week 4). No board, no XDC: the clock is defined here.
#
# Usage, from the project root:
#   D:\FPGA\2025.2\Vivado\bin\vivado.bat -mode batch -source syn/synth_ooc.tcl -tclargs <tag> [GENERIC=value ...]
#   e.g.  -tclargs baseline
#         -tclargs n1024 LOG2N=10      (K=V or K V both work)
#         -tclargs rnd_half_up RND_SEL=1   (0 convergent, 1 half-up, 2 truncate)
# Reports: syn/reports/<tag>/  (utilisation post-synth and post-route, timing summary)

set root   [file normalize [file join [file dirname [info script]] ..]]
set part   xc7a100tcsg324-1   ;# override with the FFT_PART environment variable
if {[info exists ::env(FFT_PART)]} { set part $::env(FFT_PART) }
if {[llength [get_parts -quiet $part]] == 0} {
  puts "ERROR: part $part is not installed. Install Artix-7 or set FFT_PART (e.g. xc7z020clg400-1)."
  exit 1
}
set clk_ns 10.0   ;# 100 MHz target (requirement R6)

set tag [lindex $argv 0]
if {$tag eq ""} { set tag baseline }
# vivado.bat splits K=V at '=' into two arguments (K and V), so accept both forms.
set gargs {}
set phys_opt 0
set rest [lrange $argv 1 end]
for {set i 0} {$i < [llength $rest]} {incr i} {
  set g [lindex $rest $i]
  if {[string first = $g] < 0} {
    incr i
    set g ${g}=[lindex $rest $i]
  }
  # PHYS_OPT=1 is a flow switch, not a generic: run phys_opt_design (fanout replication etc.)
  if {[string match PHYS_OPT=* $g]} { set phys_opt [string range $g 9 end]; continue }
  lappend gargs -generic $g
}
puts "generics: $gargs"
set out [file join $root syn reports $tag]
file mkdir $out

# TW_W=<w> (variant C): swap rtl/twiddle_pkg.vhd for the generated syn/twiddle/twiddle_pkg_w<w>.vhd
# (model/gen_twiddles.py --tw-w <w>); the default 18-bit package is used when TW_W is absent or 18.
set rtl_files [glob [file join $root rtl *.vhd]]
set twi [lsearch -glob $gargs TW_W=*]
if {$twi >= 0} {
  set tw [string range [lindex $gargs $twi] 5 end]
  if {$tw != 18} {
    set pkg [file join $root syn twiddle twiddle_pkg_w$tw.vhd]
    if {![file exists $pkg]} { puts "ERROR: $pkg missing (run gen_twiddles.py --tw-w $tw --out syn/twiddle/twiddle_pkg_w$tw.vhd)"; exit 1 }
    set keep {}
    foreach f $rtl_files { if {[file tail $f] ne "twiddle_pkg.vhd"} { lappend keep $f } }
    set rtl_files [concat $keep [list $pkg]]
  }
}
read_vhdl -vhdl2008 $rtl_files
# RND_SEL=0|1|2 (CONVERGENT|HALF_UP|TRUNCATE) goes through a wrapper: Vivado cannot set an enum generic.
set top fft_r2sdf
if {[lsearch -glob $gargs RND_SEL=*] >= 0} {
  read_vhdl -vhdl2008 [file join $root syn fft_r2sdf_rnd.vhd]
  set top fft_r2sdf_rnd
}
synth_design -top $top -part $part -mode out_of_context {*}$gargs
create_clock -name clk -period $clk_ns [get_ports clk]
report_utilization -file [file join $out post_synth_util.rpt]

opt_design
place_design
if {$phys_opt} { phys_opt_design }
route_design
if {$phys_opt} { phys_opt_design }
report_utilization              -file [file join $out post_route_util.rpt]
report_utilization -hierarchical -file [file join $out post_route_util_hier.rpt]
report_timing_summary           -file [file join $out post_route_timing.rpt]
# routed design checkpoint: open it with  vivado <path>/post_route.dcp  (schematic, device view, timing paths)
write_checkpoint -force [file join $out post_route.dcp]

# DSP48E1 internal registers actually used (AREG/BREG/MREG/PREG): shows whether the input/product/output
# registers sit inside the DSP or were left in fabric flip-flops.
set fh [open [file join $out dsp_regs.txt] w]
foreach c [get_cells -hier -filter {REF_NAME == DSP48E1}] {
  puts $fh "[get_property AREG $c] [get_property BREG $c] [get_property MREG $c] [get_property PREG $c]"
}
close $fh

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "RESULT $tag on $part: WNS = $wns ns at $clk_ns ns period. Reports in $out"
