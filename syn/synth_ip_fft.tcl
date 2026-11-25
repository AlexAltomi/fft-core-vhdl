# synth_ip_fft.tcl - variant I: Vivado Fast Fourier Transform IP (xfft 9.1) as vendor benchmark.
# Same flow as synth_ooc.tcl: out-of-context synthesis, place and route, 100 MHz, same part.
#
# Usage (project root):
#   vivado.bat -mode batch -source syn\synth_ip_fft.tcl -tclargs <tag> [CONFIG.key=value ...]
#   e.g.  -tclargs i_xfft_pipe
#         -tclargs i_xfft_pipe_dram memory_options_data=distributed_ram
# Default config = closest match to our core (N = 256, 16-bit in, 18-bit twiddle, scaled,
# convergent rounding, bit-reversed output, pipelined streaming I/O = 1 sample per clock).
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7z020clg400-1
if {[info exists ::env(FFT_PART)]} { set part $::env(FFT_PART) }
set clk_ns 10.0

set tag [lindex $argv 0]
if {$tag eq ""} { set tag i_xfft_pipe }
set cfg [dict create \
  transform_length 256 \
  implementation_options pipelined_streaming_io \
  data_format fixed_point \
  input_width 16 \
  phase_factor_width 18 \
  scaling_options scaled \
  rounding_modes convergent_rounding \
  output_ordering bit_reversed_order \
  target_clock_frequency 100 \
  target_data_throughput 100 ]
# override / extend from the command line (vivado.bat splits K=V at '=', so accept both forms)
set rest [lrange $argv 1 end]
for {set i 0} {$i < [llength $rest]} {incr i} {
  set g [lindex $rest $i]
  if {[string first = $g] < 0} { incr i; set g ${g}=[lindex $rest $i] }
  lassign [split $g =] k v
  dict set cfg $k $v
}

set out [file join $root syn reports $tag]
set work [file join $root syn ip_work $tag]
file mkdir $out $work
create_project -in_memory ipbench -part $part
set_property target_language VHDL [current_project]
create_ip -name xfft -vendor xilinx.com -library ip -version 9.1 -module_name xfft_bench -dir $work
set ipc [get_ips xfft_bench]
foreach {k v} $cfg {
  if {[catch {set_property CONFIG.$k $v $ipc} err]} { puts "ERROR setting $k=$v : $err"; exit 1 }
}
set fh [open [file join $out ip_config.txt] w]
foreach p [lsort [list_property $ipc CONFIG.*]] { puts $fh "$p = [get_property $p $ipc]" }
close $fh
puts "ip config: $cfg"

generate_target {synthesis} $ipc
synth_design -top xfft_bench -part $part -mode out_of_context
create_clock -name clk -period $clk_ns [get_ports aclk]
report_utilization -file [file join $out post_synth_util.rpt]
opt_design
place_design
route_design
report_utilization -file [file join $out post_route_util.rpt]
report_utilization -hierarchical -file [file join $out post_route_util_hier.rpt]
report_timing_summary -file [file join $out post_route_timing.rpt]
write_checkpoint -force [file join $out post_route.dcp]
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "RESULT $tag on $part: WNS = $wns ns at $clk_ns ns period. Reports in $out"
