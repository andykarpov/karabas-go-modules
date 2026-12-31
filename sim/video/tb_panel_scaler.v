`timescale 1ns / 1ps
// kg_panel_scaler: a picture (+pic, hex) in a VESA mode (+mode 0: 640 x 480 at 25 MHz, 1: 800 x 600 at 40 MHz, 2: 800 x 600
// at 40.91 MHz, 3: 720 x 576 of the TS-Conf at 28.03 MHz), +frames locked frames of the panel into +out; the timing of the panel: 1024 pixels a line, 768 lines,
// 772 .. 812 lines a frame, no line shorter than HTOT. Then the core stops: black frames go on.
module tb_panel_scaler;

parameter BITS = 8;
parameter BANK_AW = 13;
parameter HTOT8 = 2062;
parameter DELAY8 = 6000;
parameter RING6 = 12;
parameter RING8 = 2;
parameter RING7 = 0;

integer mode, nframes, f, errors;
reg [8*200-1:0] pic, outname;
real half;
integer HV, HT, VV, VT;
reg [23:0] mem [0:800*600-1];

reg sclk = 0, clk = 0;
always #(half) sclk = ~sclk;
always #5 clk = ~clk;

integer x = 0, y = 0;
reg [23:0] s_rgb = 0;
reg s_de = 0, stop = 0;
always @(posedge sclk) begin
	s_de <= x < HV && y < VV && !stop;
	s_rgb <= (x < HV && y < VV) ? mem[y * HV + x] : 24'hxxxxxx;
	if (x == HT - 1) begin
		x <= 0;
		y <= (y == VT - 1) ? 0 : y + 1;
	end
	else x <= x + 1;
end

wire [17:0] rgb;
wire hs, vs, de, locked;
kg_panel_scaler #(.BITS(BITS), .BANK_AW(BANK_AW), .M640_RING(RING6), .M800_HTOT(HTOT8), .M800_DELAY(DELAY8), .M800_RING(RING8), .M720_RING(RING7)) dut (
	.sclk(sclk), .s_rgb(s_rgb), .s_de(s_de), .clk(clk), .rgb(rgb), .hs(hs), .vs(vs), .de(de), .locked(locked));

// the frames: from vs to vs
integer lines = 0, act = 0, px = 0, since = 0, hsn = 0, frames = 0, black = 0, nlast = 0, minl = 99999, maxl = 0;
reg de_d = 0, vs_d = 1, hs_d = 1, whole = 0;
reg lost = 0;
always @(posedge clk) begin
	de_d <= de; vs_d <= vs; hs_d <= hs;
	since <= since + 1;
	if (de) px <= px + 1;
	if (de && whole && !lost) $fdisplay(f, "%05x", rgb);
	if (de && lost && !locked && rgb != 0) begin errors = errors + 1; $display("ERROR: not black"); end
	if (de_d && !de) begin
		act <= act + 1; px <= 0;
		if (whole && px != 1024) begin errors = errors + 1; $display("ERROR: a line of %0d pixels", px); end
	end
	if (hs_d && !hs) begin
		lines <= lines + 1; since <= 1;
		if (whole && lines > 0) begin
			if (since < minl) minl = since;
			if (since > maxl) maxl = since;
		end
	end
	if (vs_d && !vs) begin
		if (whole) begin
			if (act != 768) begin errors = errors + 1; $display("ERROR: %0d lines with a picture", act); end
			if (lines < 772 || lines > 812) begin errors = errors + 1; $display("ERROR: %0d lines in a frame", lines); end
			nlast = lines;
			if (!lost) frames = frames + 1; else black = black + 1;
		end
		lines <= 0; act <= 0;
		whole <= lost ? !locked : locked;
		if ((lost ? !locked : locked) && !lost) $fdisplay(f, "frame");
		if (frames == nframes && !lost) begin
			$display("mode %0d: %0d lines a frame, %0d .. %0d clocks a line", mode, nlast, minl, maxl);
			lost <= 1; stop <= 1; whole <= 0;
		end
		if (black == 2) begin
			$display("no video: %0d lines a frame", nlast);
			$display("tb_panel_scaler: %0d errors", errors);
			$finish;
		end
	end
end

initial begin
	errors = 0;
	if (!$value$plusargs("mode=%d", mode)) mode = 1;
	if (!$value$plusargs("frames=%d", nframes)) nframes = 2;
	if (!$value$plusargs("pic=%s", pic)) pic = "pic.hex";
	if (!$value$plusargs("out=%s", outname)) outname = "out.txt";
	half = (mode == 0) ? 20.0 : (mode == 1) ? 12.5 : (mode == 2) ? 12.2222 : 17.8378;
	HV = (mode == 0) ? 640 : (mode == 3) ? 720 : 800;  HT = (mode == 0) ? 800 : (mode == 3) ? 896 : 1056;
	VV = (mode == 0) ? 480 : (mode == 3) ? 576 : 600;  VT = (mode == 0) ? 525 : (mode == 3) ? 640 : 628;
	$readmemh(pic, mem, 0, HV * VV - 1);
	f = $fopen(outname, "w");
	#250000000 $display("ERROR: timeout"); $display("tb_panel_scaler: 1 errors"); $finish;
end
endmodule
