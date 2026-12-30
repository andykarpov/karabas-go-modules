`timescale 1ps / 1ps
// kg_lvds_panel whole, on the PLL, BUFPLL and OSERDES2 of the unisims, without a video: high impedance until on, then the
// black frames of the nominal timing: 1024 pixels with DE in a line of 2084 clocks of 10 ns; high impedance again after off.
module tb_lvds_panel;
reg clk50 = 0, on = 0;
always #10000 clk50 = ~clk50;
wire [3:0] p, n;
wire locked;
kg_lvds_panel dut (.clk50(clk50), .on(on), .sclk(clk50), .s_rgb(24'hffffff), .s_de(1'b0), .lvds_p(p), .lvds_n(n), .locked(locked));

integer errors = 0, lines = 0, des = 0;
reg check = 0, de_d = 0;
reg [6:0] ck = 0, d2 = 0, d0 = 0;
time t_rise, t_ck = 0;
always @(posedge p[3]) if (check) begin
	if (t_ck != 0 && ($time - t_ck < 9990 || $time - t_ck > 10010)) begin errors = errors + 1; $display("ERROR: the clock %0d ps", $time - t_ck); end
	t_ck = $time;
end
// a bit is 1428.6 ps: sampled in the middle by the clock of the pll
always @(negedge dut.ioclk) if (check) begin
	ck = { ck[5:0], p[3] }; d2 = { d2[5:0], p[2] }; d0 = { d0[5:0], p[0] };
	if (n !== ~p) begin errors = errors + 1; if (errors < 10) $display("ERROR: %b %b", p, n); end
	if (ck == 7'b1100011) begin
		if (d0 !== 0 || d2[3:0] !== 0) begin errors = errors + 1; if (errors < 10) $display("ERROR: not black"); end
		if (d2[6] && !de_d) begin           // the check starts inside a line: the first one is cut
			if (lines > 1 && ($time - t_rise < 20839000 || $time - t_rise > 20841000)) begin errors = errors + 1; $display("ERROR: a line of %0d ps", $time - t_rise); end
			t_rise = $time; lines = lines + 1; des = 0;
		end
		if (!d2[6] && de_d && lines > 1 && des != 1024) begin errors = errors + 1; $display("ERROR: %0d pixels", des); end
		if (d2[6]) des = des + 1;
		de_d = d2[6];
	end
end

initial begin
	wait (dut.ready === 1'b1);
	#1000000;
	if (p !== 4'bzzzz || n !== 4'bzzzz) begin errors = errors + 1; $display("ERROR: driven before on: %b", p); end
	on = 1;
	#1000000 check = 1;
	#105000000 check = 0;
	if (lines < 5) begin errors = errors + 1; $display("ERROR: %0d lines", lines); end
	on = 0;
	#1000000 if (p !== 4'bzzzz) begin errors = errors + 1; $display("ERROR: driven after off"); end
	$display("%0d lines", lines);
	$display("tb_lvds_panel: %0d errors", errors);
	$finish;
end
initial #2000000000 begin $display("ERROR: timeout, no lock"); $display("tb_lvds_panel: 1 errors"); $finish; end
endmodule
