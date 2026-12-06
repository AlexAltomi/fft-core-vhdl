# list_ip.tcl - which FFT-related IP does this Vivado install know? (needed for variant I)
# Usage: vivado.bat -mode batch -source syn\list_ip.tcl
set part xc7z020clg400-1
if {[info exists ::env(FFT_PART)]} { set part $::env(FFT_PART) }
create_project -in_memory ipcheck -part $part
puts "== IP definitions with fft in the name"
foreach d [get_ipdefs -all -filter {NAME =~ *fft*}] { puts "IPDEF $d" }
puts "== licence status (hint only)"
catch { report_property [lindex [get_ipdefs -all -filter {NAME =~ *xfft*}] 0] } msg
puts $msg
