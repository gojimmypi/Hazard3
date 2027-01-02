create_clock -name clk25 -period 40.000 [get_ports clk25]
create_clock -name divided_clk -period 80.000 [get_nets divided_clk]
