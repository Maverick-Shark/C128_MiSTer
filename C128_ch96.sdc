# The template defines the HPS and system clocks. Keep the system PLL
# outputs related. Each of the other C128 PLLs runs independently.
set_clock_groups -asynchronous -group [get_clocks {*|pll_vdc|pll_vdc_inst|altera_pll_i|*|divclk}]
set_clock_groups -asynchronous -group [get_clocks {*|video_switch|pll_video|pll_video_inst|altera_pll_i|*|divclk}]
set_clock_groups -asynchronous -group [get_clocks {*|pll_psram|altera_pll_i|*|divclk}]
# Capture phase changes during calibration. The template checks placement
# of the pad registers separately after fitting.
set_false_path -from [get_clocks {*|pll_psram|altera_pll_i|*|counter[1].output_counter|divclk}]

# Net delay constraints still apply between asynchronous clock groups.
# Bound the direct crossings for the bundled request and fixed response sample.
# Quartus can replicate registers during fitting. Check each logical bit
# separately so a replica cannot mask a missing bit, then constrain all copies.
set vdc_missing {}
foreach {group controls bus} {
   vdc_req_src {vdcReq}                         {}
   vdc_req_dst {vdcReqMeta}                     {}
   vdc_cmd_src {vdcSelect vdcWe vdcRs}          vdcWriteData
   vdc_cmd_dst {vdcBusSelect vdcBusWe vdcBusRs} vdcBusData
   vdc_rsp_src {}                               vdc|db_out
   vdc_rsp_dst {}                               vdcData
} {
   set names {}
   foreach control $controls {
      lappend names sys_top|emu|fpga64|$control
   }
   if {$bus ne ""} {
      for {set bit 0} {$bit < 8} {incr bit} {
         lappend names [format {sys_top|emu|fpga64|%s[%d]} $bus $bit]
      }
   }
   foreach name $names {
      if {[get_collection_size [get_registers -nowarn $name]] == 0} {
         lappend vdc_missing $name
      }
   }
   set $group [get_registers -nowarn $names]
}

if {[llength $vdc_missing] == 0} {
   set_net_delay -max 4.0 -from $vdc_req_src -to $vdc_req_dst
   set_net_delay -max 8.0 -from $vdc_cmd_src -to $vdc_cmd_dst
   set_net_delay -max 4.0 -from $vdc_rsp_src -to $vdc_rsp_dst
} elseif {[info exists ::quartus(nameofexecutable)] &&
          $::quartus(nameofexecutable) eq "quartus_sta"} {
   error "Missing VDC bus crossing registers: [join $vdc_missing {, }]"
}
