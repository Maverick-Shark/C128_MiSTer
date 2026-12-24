# The template defines the HPS and system clocks. Keep the system PLL
# outputs related. Each of the other C128 PLLs runs independently.
set_clock_groups -asynchronous -group [get_clocks {*|pll_vdc|pll_vdc_inst|altera_pll_i|*|divclk}]
set_clock_groups -asynchronous -group [get_clocks {*|video_switch|pll_video|pll_video_inst|altera_pll_i|*|divclk}]
set_clock_groups -asynchronous -group [get_clocks {*|pll_psram|altera_pll_i|*|divclk}]
# Capture phase changes during calibration. The template checks placement
# of the pad registers separately after fitting.
set_false_path -from [get_clocks {*|pll_psram|altera_pll_i|*|counter[1].output_counter|divclk}]
