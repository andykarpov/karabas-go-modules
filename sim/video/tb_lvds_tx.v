`timescale 1ps / 1ps
// kg_lvds_tx on the OSERDES2, BUFPLL and OBUFTDS of the unisims: a receiver of its own takes 7 bits a pixel clock from each
// pair, finds the clock word 1100011 and compares the pixels sent; also with ORDER / INVERT, and off (high impedance).
module tb_lvds_tx;

reg ioclk_pll = 0, clk = 0, locked = 0, reset = 1, on = 0;
integer k = 0, errors = 0;
// 700 MHz and 100 MHz, their edges together
always #714 begin
	ioclk_pll = ~ioclk_pll;
	if (ioclk_pll) begin
		if (k == 0) clk = 1;
		if (k == 3) clk = 0;
		k = (k == 6) ? 0 : k + 1;
	end
end
wire ioclk, strobe, lock;
BUFPLL #(.DIVIDE(7)) bufpll (.PLLIN(ioclk_pll), .GCLK(clk), .LOCKED(locked), .IOCLK(ioclk), .SERDESSTROBE(strobe), .LOCK(lock));

reg [20:0] pix = 21'h155555;               // { vs, hs, de, rgb }
always @(posedge clk) pix <= #100 { pix[19:0], pix[20] ^ pix[18] };
wire [3:0] p, n, p2, n2;
kg_lvds_tx tx (.clk(clk), .ioclk(ioclk), .strobe(strobe), .reset(reset), .on(on), .rgb(pix[17:0]), .hs(pix[19]), .vs(pix[20]), .de(pix[18]),
	.lvds_p(p), .lvds_n(n));
kg_lvds_tx #(.ORDER(8'b00_01_11_10), .INVERT(4'b0101)) tx2 (.clk(clk), .ioclk(ioclk), .strobe(strobe), .reset(reset), .on(on),
	.rgb(pix[17:0]), .hs(pix[19]), .vs(pix[20]), .de(pix[18]), .lvds_p(p2), .lvds_n(n2));

// the pairs in the middle of a bit; the first bit is the oldest
reg [7*4-1:0] sh0 = 0, sh1 = 0, sh2 = 0, shc = 0;
integer bitn = 0, good = 0, words = 0, i, d, lat = -1;
reg [20:0] sent [0:31];
integer sn = 0;
always @(posedge clk) begin sent[sn % 32] = pix; sn = sn + 1; end
reg [6:0] w0, w1, w2, wc;
reg [20:0] got;
reg check = 0;
always @(negedge ioclk_pll) if (check) begin
	sh0 = { sh0[26:0], p[0] }; sh1 = { sh1[26:0], p[1] }; sh2 = { sh2[26:0], p[2] }; shc = { shc[26:0], p[3] };
	if (n !== ~p || n2 !== ~p2) begin errors = errors + 1; if (errors < 10) $display("ERROR: p %b n %b", p, n); end
	// ORDER 00_01_11_10: pair 0 lane 2, pair 1 the clock, pair 2 lane 1, pair 3 lane 0; pairs 0 and 2 inverted
	if (p2 !== { p[0], ~p[1], p[3], ~p[2] }) begin errors = errors + 1; if (errors < 10) $display("ERROR: order %b %b", p, p2); end
	bitn = bitn + 1;
	if (shc[6:0] == 7'b1100011 && bitn >= 14) begin
		w0 = sh0[6:0]; w1 = sh1[6:0]; w2 = sh2[6:0];
		// w[6] is the first bit
		got = { w2[5], w2[4], w2[6], w0[5:0], w1[4:0], w0[6], w2[3:0], w1[6], w1[5] };
		words = words + 1;
		if (lat < 0) begin
			for (d = 1; d < 12; d = d + 1) if (lat < 0 && sent[(sn - d + 64) % 32] === got) lat = d;
			if (lat < 0) begin errors = errors + 1; $display("ERROR: the word %h was not sent", got); end
		end
		else if (sent[(sn - lat + 64) % 32] !== got) begin errors = errors + 1; if (errors < 10) $display("ERROR: %h, not %h", got, sent[(sn - lat + 64) % 32]); end
	end
end

initial begin
	#200000 locked = 1;
	wait (lock);
	repeat (5) @(posedge clk);
	reset <= #100 0;
	repeat (20) @(posedge clk);
	if (p !== 4'bzzzz || n !== 4'bzzzz) begin errors = errors + 1; $display("ERROR: driven while off: %b %b", p, n); end
	on <= #100 1;
	repeat (20) @(posedge clk);
	check = 1;
	repeat (2000) @(posedge clk);
	check = 0;
	if (words < 1990) begin errors = errors + 1; $display("ERROR: %0d words", words); end
	on <= #100 0;
	repeat (20) @(posedge clk);
	if (p !== 4'bzzzz) begin errors = errors + 1; $display("ERROR: driven after off"); end
	$display("%0d words", words);
	$display("tb_lvds_tx: %0d errors", errors);
	$finish;
end
endmodule
