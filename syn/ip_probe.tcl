# ip_probe.tcl - create one xfft IP in memory and dump every CONFIG property with its allowed values,
# so the benchmark config (variant I) uses the exact names/values of this Vivado version.
# Output: syn/reports/ip_probe.txt   (IP work files go to syn/ip_work, git-ignored)
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7z020clg400-1
if {[info exists ::env(FFT_PART)]} { set part $::env(FFT_PART) }
file mkdir [file join $root syn reports]
file mkdir [file join $root syn ip_work]
create_project -in_memory ipprobe -part $part
set_property target_language VHDL [current_project]
create_ip -name xfft -vendor xilinx.com -library ip -version 9.1 -module_name xfft_probe -dir [file join $root syn ip_work]
set ipc [get_ips xfft_probe]
set fh [open [file join $root syn reports ip_probe.txt] w]
foreach p [lsort [list_property $ipc CONFIG.*]] {
  set vals ""
  catch { set vals [list_property_value $p $ipc] }
  puts $fh "$p = [get_property $p $ipc]    allowed: $vals"
}
close $fh
puts "wrote syn/reports/ip_probe.txt"
