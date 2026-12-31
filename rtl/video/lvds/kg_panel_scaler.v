`timescale 1ns / 1ps
`default_nettype wire

/*
 kg_panel_scaler.v

 The video of a core on a 1024 x 768 panel: 640 x 480 or 800 x 600 as the full screen (8 / 5 or 32 / 25, both exact),
 720 x 576 as 960 x 720 (4 / 3 by 5 / 4) in a black frame; bilinear, 6 bits a colour with an ordered dither. No frame buffer: the frames of the panel are
 locked to those of the core, with a ring of a few lines in block RAM.

 The panel (LTN097XL01-A01, karabas-sodimm-pcb docs/panel.md) has 772 .. 812 lines a frame at 100 MHz.
 One frame of the panel lasts one frame of the core: LINES lines of HTOT clocks, and the last line is as much
 longer as is left until the next frame starts, DELAY clocks after the first pixel of the core's frame.

 The numbers of a mode, with T = clk clocks of a line of the core and s = 5 / 8 or 25 / 32 its lines per panel line:
   HTOT    s * T or a little more (the picture of the panel then falls behind the core by HTOT - s * T a line);
   LINES   the clocks of a frame of the core / HTOT, rounded down: 772 .. 812;
   DELAY   the panel must not read a line before it is written nor after it is written over:
           T + (the visible part of T) - 1024 + reserve <= DELAY <= (2 * RING - 1) * T - 768 * (HTOT - s * T) - reserve;
   RING    lines in each of the two banks (even / odd lines), RING * width <= 2 ** BANK_AW. 0: the mode is not
           used, the panel stays black.
 For VESA modes, clk 100 MHz (sim/video/panel_ref.py checks the numbers):
   800 x 600, 40 MHz     T 2640    HTOT 2062  LINES 804  DELAY 6000  RING 2
   800 x 600, 40.91 MHz  T 2581.3  HTOT 2016  LINES 804  DELAY 5920  RING 2
   720 x 576, 28.03 MHz  T 3196.5  HTOT 2557  LINES 800  DELAY 7570  RING 2 (the TS-Conf, 48.9 Hz: its 640 lines are
                         just 800 of the panel. The full 768 lines would need 31 lines of the core in the ring: 288
                         pairs of lines take 90 % of its frame, the panel has at most 95 % for its picture)
   640 x 480, 25 MHz     T 3200    HTOT 2074  LINES 810  DELAY 11000  RING 12 (its 525 lines would make 840 of
                         the panel: longer lines, and 18 lines of the core more in the ring)

 The mode is measured (the pixels of a line, the lines of a frame, two frames in a row). Without a known mode, or when the core stops
 its video, the panel gets black frames of its nominal timing (2084 x 800), so it always has a valid signal.
 BITS: the bits a colour in the ring, 8 or 6 (dithered on the way in: one block RAM a line of 800 pixels less a half).
 hs / vs are negative. de, hs, vs and rgb come out together.
*/

module kg_panel_scaler #(
	parameter BITS = 8,
	parameter BANK_AW = 11,        // words of a bank: 2 ** BANK_AW
	parameter M640_HTOT = 2074,
	parameter M640_LINES = 810,
	parameter M640_DELAY = 11000,
	parameter M640_RING = 0,
	parameter M800_HTOT = 2062,
	parameter M800_LINES = 804,
	parameter M800_DELAY = 6000,
	parameter M800_RING = 2,
	parameter M720_HTOT = 2557,
	parameter M720_LINES = 800,
	parameter M720_DELAY = 7570,
	parameter M720_RING = 0
) (
	// the video of the core
	input wire sclk,
	input wire [23:0] s_rgb,
	input wire s_de,               // no syncs: 2048 clocks without de end the frame

	// the panel
	input wire clk,
	output reg [17:0] rgb = 18'd0, // { r, g, b }
	output reg hs = 1'b1,
	output reg vs = 1'b1,
	output reg de = 1'b0,
	output wire locked             // clk: the picture of the core is shown
);

/* verilator lint_off UNUSEDSIGNAL */      // the rounding bits, the high address bits of a small ring

// 4 x 4 ordered dither, 0 .. 15
function [3:0] bayer(input [1:0] x, input [1:0] y);
	case ({ y, x })
		4'h0: bayer = 4'd0;   4'h1: bayer = 4'd8;   4'h2: bayer = 4'd2;   4'h3: bayer = 4'd10;
		4'h4: bayer = 4'd12;  4'h5: bayer = 4'd4;   4'h6: bayer = 4'd14;  4'h7: bayer = 4'd6;
		4'h8: bayer = 4'd3;   4'h9: bayer = 4'd11;  4'ha: bayer = 4'd1;   4'hb: bayer = 4'd9;
		4'hc: bayer = 4'd15;  4'hd: bayer = 4'd7;   4'he: bayer = 4'd13;  default: bayer = 4'd5;
	endcase
endfunction

// 8.2 bits + the dither -> 6 bits
function [5:0] to6(input [9:0] v, input [3:0] d);
	reg [10:0] s;
	begin
		s = { 1'b0, v } + { 7'd0, d };
		to6 = s[10] ? 6'd63 : s[9:4];
	end
endfunction

localparam [11:0] HTOT_640 = M640_HTOT - 1, HTOT_800 = M800_HTOT - 1, HTOT_720 = M720_HTOT - 1, HTOT_0 = 2084 - 1;
localparam [9:0] LINES_640 = M640_LINES - 1, LINES_800 = M800_LINES - 1, LINES_720 = M720_LINES - 1, LINES_0 = 800 - 1;
localparam [15:0] DELAY_640 = M640_DELAY, DELAY_800 = M800_DELAY, DELAY_720 = M720_DELAY;
localparam [3:0] SLOT_640 = (M640_RING != 0) ? M640_RING - 1 : 0, SLOT_800 = (M800_RING != 0) ? M800_RING - 1 : 0, SLOT_720 = (M720_RING != 0) ? M720_RING - 1 : 0;
localparam [13:0] W_640 = 640, W_800 = 800, W_720 = 720;
localparam [1:0] NONE = 2'd0, IS_640 = 2'd1, IS_800 = 2'd2, IS_720 = 2'd3;
localparam HAS_720 = M720_RING != 0, ONLY_720 = HAS_720 && M640_RING == 0 && M800_RING == 0; // constants: less logic
localparam [11:0] X0_720 = 12'd32;         // the picture 960 x 720: its left edge; the 24 lines above it end the frame

// ------------------------------------------------------------------ the core: into the ring (sclk)

reg [23:0] in_rgb = 24'd0;
reg in_de = 1'b0;
reg [10:0] in_x = 11'd0;                   // the pixel in in_rgb, after the line its last one
reg [9:0] in_y = 10'd0;                    // the line, after the frame the number of lines
reg [11:0] gap = 12'd0;                    // clocks without de
reg w640 = 1'b0, w800 = 1'b0, w720 = 1'b0;              // the width of the last line
reg [1:0] seen = NONE;                     // the mode of the last frame
reg [1:0] mode_w = NONE;                   // of the last two: it changes only between the frames
reg frame_t = 1'b0;                        // toggles at the first pixel of a frame of a mode in use

wire [1:0] seen_n = (w640 && in_y == 10'd480 && M640_RING != 0) ? IS_640 :
	(w800 && in_y == 10'd600 && M800_RING != 0) ? IS_800 :
	(w720 && in_y == 10'd576 && HAS_720) ? IS_720 : NONE;
wire w_800 = mode_w == IS_800;
wire w_720 = ONLY_720 || (HAS_720 && mode_w == IS_720);
wire [3:0] w_last = w_720 ? SLOT_720 : w_800 ? SLOT_800 : SLOT_640;
wire [13:0] w_width = w_720 ? W_720 : w_800 ? W_800 : W_640;
reg [3:0] w_slot = 4'd0;
reg [13:0] w_base = 14'd0;

always @(posedge sclk) begin
	in_rgb <= s_rgb;
	in_de <= s_de;
	if (s_de) in_x <= in_de ? in_x + 11'd1 : 11'd0;
	if (s_de && !in_de && in_y == 10'd0 && mode_w != NONE) frame_t <= ~frame_t;

	if (in_de && !s_de) begin              // the end of a line
		in_y <= in_y + 10'd1;
		w640 <= in_x == 11'd639;
		w800 <= in_x == 11'd799;
		w720 <= in_x == 11'd719;
		if (in_y[0]) begin                 // the next two lines
			w_slot <= (w_slot == w_last) ? 4'd0 : w_slot + 4'd1;
			w_base <= (w_slot == w_last) ? 14'd0 : w_base + w_width;
		end
	end

	if (in_de) gap <= 12'd0;
	else if (!gap[11]) gap <= gap + 12'd1;
	if (gap == 12'd2047) begin             // the end of the frame
		seen <= seen_n;
		mode_w <= (seen_n == seen) ? seen_n : NONE;
		in_y <= 10'd0;
		w_slot <= 4'd0;
		w_base <= 14'd0;
	end
end

wire [3:0] in_d = bayer(in_x[1:0], in_y[1:0]);
wire [17:0] in_6 = { to6({ in_rgb[23:16], 2'b00 }, in_d), to6({ in_rgb[15:8], 2'b00 }, in_d), to6({ in_rgb[7:0], 2'b00 }, in_d) };
reg [3*BITS-1:0] wd = 0;
reg [13:0] wa = 14'd0;             // BANK_AW bits of it are used
reg we_e = 1'b0, we_o = 1'b0;
always @(posedge sclk) begin
	wa <= w_base + { 3'd0, in_x };
	we_e <= in_de && !in_y[0];
	we_o <= in_de && in_y[0];
end
generate
	if (BITS == 8) begin : g_in8
		always @(posedge sclk) wd <= in_rgb;
	end
	else begin : g_in6
		always @(posedge sclk) wd <= in_6;
	end
endgenerate

reg [13:0] ra_e = 14'd0, ra_o = 14'd0;
wire [3*BITS-1:0] q_e, q_o;
kg_sdpram #(.DW(3*BITS), .AW(BANK_AW)) ring_e (.clka(sclk), .wea(we_e), .addra(wa[BANK_AW-1:0]), .dina(wd), .clkb(clk), .enb(1'b1), .addrb(ra_e[BANK_AW-1:0]), .doutb(q_e));
kg_sdpram #(.DW(3*BITS), .AW(BANK_AW)) ring_o (.clka(sclk), .wea(we_o), .addra(wa[BANK_AW-1:0]), .dina(wd), .clkb(clk), .enb(1'b1), .addrb(ra_o[BANK_AW-1:0]), .doutb(q_o));

// ------------------------------------------------------------------ the frame of the panel (clk)

wire frame_s;
wire [1:0] mode_s;                         // stable long before the toggle
kg_sync #(.W(1), .STAGES(3)) sync_frame (.clk(clk), .d(frame_t), .q(frame_s));
kg_sync #(.W(2)) sync_mode (.clk(clk), .d(mode_w), .q(mode_s));

reg frame_p = 1'b0;
reg wait_on = 1'b0;
reg [15:0] wait_n = 16'd0;
reg go = 1'b0;                             // the first line of the panel starts
always @(posedge clk) begin
	frame_p <= frame_s;
	go <= 1'b0;
	if (frame_s != frame_p) begin
		wait_on <= 1'b1;
		wait_n <= (ONLY_720 || (HAS_720 && mode_s == IS_720)) ? DELAY_720 : (mode_s == IS_800) ? DELAY_800 : DELAY_640;
	end
	else if (wait_on) begin
		wait_n <= wait_n - 16'd1;
		if (wait_n == 16'd1) begin
			wait_on <= 1'b0;
			go <= 1'b1;
		end
	end
end

reg [1:0] mode = NONE;                     // NONE: black frames of the nominal timing
reg [11:0] h = 12'd0;
reg [9:0] v = 10'd0;
reg [12:0] over = 13'd0;                   // clocks after the last line of a locked frame
wire is_720 = HAS_720 && mode == IS_720;
wire [11:0] h_last = is_720 ? HTOT_720 : (mode == IS_800) ? HTOT_800 : (mode == IS_640) ? HTOT_640 : HTOT_0;
wire [9:0] v_last = is_720 ? LINES_720 : (mode == IS_800) ? LINES_800 : (mode == IS_640) ? LINES_640 : LINES_0;
always @(posedge clk) begin
	if (go) begin
		mode <= mode_s;
		h <= 12'd0;
		v <= 10'd0;
		over <= 13'd0;
	end
	else if (h != h_last)
		h <= h + 12'd1;
	else if (v != v_last) begin
		h <= 12'd0;
		v <= v + 10'd1;
	end
	else if (mode == NONE || over[12]) begin // the core has stopped: black
		mode <= NONE;
		h <= 12'd0;
		v <= 10'd0;
		over <= 13'd0;
	end
	else
		over <= over + 13'd1;              // the last line waits for the next frame
end
assign locked = mode != NONE;

// ------------------------------------------------------------------ the lines of the ring for a line of the panel

// top = line * 25 / 32, 5 / 8 or 4 / 5 (26 25 26 25 26 of 32): the line of the core l_n and l_f / 32 of the way to the next one. The even one of the two
// is at base_e in its bank, the odd one at base_o.
wire m800 = mode == IS_800;
wire m720 = ONLY_720 || is_720;
reg [2:0] l_five = 3'd0;                   // 0 .. 4: the line of the five of 4 / 5
wire [4:0] step = m720 ? 5'd24 : m800 ? 5'd25 : 5'd20; // 32nds, of the pixels
wire [4:0] l_inc = m720 ? { 4'b1100, 1'b1 } + { 4'd0, ~l_five[0] } : step; // of the lines
wire [13:0] r_width = m720 ? W_720 : m800 ? W_800 : W_640;
wire [3:0] r_slot = m720 ? SLOT_720 : m800 ? SLOT_800 : SLOT_640;
wire [9:0] l_max = m720 ? 10'd575 : m800 ? 10'd599 : 10'd479;
reg [9:0] l_n = 10'd0;
reg [4:0] l_f = 5'd0;
reg [3:0] slot_e = 4'd0, slot_o = 4'd0;
reg [13:0] base_e = 14'd0, base_o = 14'd0;
wire [5:0] l_sum = { 1'b0, l_f } + { 1'b0, l_inc };
reg l_step = 1'b0;
always @(posedge clk) begin
	l_step <= h == 12'd1100;               // in the blank part
	if (go) begin
		l_n <= 10'd0;
		l_f <= 5'd0;
		l_five <= 3'd0;
		slot_e <= 4'd0;
		slot_o <= 4'd0;
		base_e <= 14'd0;
		base_o <= 14'd0;
	end
	else if (l_step) begin
		l_f <= l_sum[4:0];
		l_five <= l_five[2] ? 3'd0 : l_five + 3'd1;
		if (l_sum[5]) begin
			l_n <= l_n + 10'd1;
			if (l_n[0]) begin              // the odd line is done
				slot_o <= (slot_o == r_slot) ? 4'd0 : slot_o + 4'd1;
				base_o <= (slot_o == r_slot) ? 14'd0 : base_o + r_width;
			end
			else begin
				slot_e <= (slot_e == r_slot) ? 4'd0 : slot_e + 4'd1;
				base_e <= (slot_e == r_slot) ? 14'd0 : base_e + r_width;
			end
		end
	end
end
wire [4:0] fv = (l_n == l_max) ? 5'd0 : l_f; // no line after the last one

// ------------------------------------------------------------------ the pixels (clk)

// h 0 (720 x 576: X0_720, all of the below that much later) reads pixel 0 of the core; h n + 1 is pixel n of the panel, p_f / 32 of the way from p_n to p_n + 1 of the core:
// p_n + 1 is read, p_n is the one read before. The registers of h: 1 ra0, 2 ra_*, 3 the block RAM, 4 a b, 5 d, 6 m,
// 7 col, 8 c_q p_q, 9 dh, 10 mh, 11 x, 12 rgb. The line (l_n, fv, v) changes long after the last of them.
localparam LAT = 12;
reg [10:0] p_n = 11'd0;
reg [4:0] p_f = 5'd0;
reg p_new = 1'b0;                          // p_n is not the one of the pixel before
wire [5:0] p_sum = { 1'b0, p_f } + { 1'b0, step };
reg [10:0] ra0 = 11'd0;
reg [7:1] new_z = 7'd0;                    // [n]: with register n
reg [44:0] fh_z = 45'd0;                   // [5 * n - 5 +: 5]: with register n
reg [LAT-1:1] de_z = 0, hs_z = 0, vs_z = 0; // [n]: with register n
reg [2*LAT-3:0] hx_z = 0;                  // [2 * n - 2 +: 2]: with register n
always @(posedge clk) begin
	if (h == (m720 ? X0_720 : 12'd0)) begin
		p_n <= 11'd0;
		p_f <= 5'd0;
		p_new <= 1'b1;
		ra0 <= 11'd0;
	end
	else begin
		p_n <= p_n + { 10'd0, p_sum[5] };
		p_f <= p_sum[4:0];
		p_new <= p_sum[5];
		ra0 <= p_n + 11'd1;
	end
	new_z <= { new_z[6:1], p_new };
	fh_z <= { fh_z[39:0], (p_n == (m720 ? 11'd719 : m800 ? 11'd799 : 11'd639)) ? 5'd0 : p_f };   // no pixel after the last one
	ra_e <= base_e + { 3'd0, ra0 };
	ra_o <= base_o + { 3'd0, ra0 };
	de_z <= { de_z[LAT-2:1], h >= 12'd1 && h <= 12'd1024 && (m720 ? (v < 10'd744 || v >= 10'd776) : v < 10'd768) };
	hs_z <= { hs_z[LAT-2:1], h >= 12'd1048 && h < 12'd1184 };
	vs_z <= { vs_z[LAT-2:1], m720 ? (v >= 10'd746 && v < 10'd752) : (v >= 10'd770 && v < 10'd776) };
	hx_z <= { hx_z[2*LAT-5:0], h[1:0] };
end

wire [29:0] px;                            // 8.2 bits a colour, register 11
genvar c;
generate for (c = 0; c < 3; c = c + 1) begin : g_c
	wire [9:0] e10, o10;                   // 8.2 bits, 0 .. 1023
	if (BITS == 8) begin : g_8
		assign e10 = { q_e[8*c +: 8], q_e[8*c+6 +: 2] };
		assign o10 = { q_o[8*c +: 8], q_o[8*c+6 +: 2] };
	end
	else begin : g_6
		assign e10 = { q_e[6*c +: 6], q_e[6*c+2 +: 4] };
		assign o10 = { q_o[6*c +: 6], q_o[6*c+2 +: 4] };
	end
	// between the two lines, then between the two pixels: a + ((b - a) * f + 16) / 32, each in one DSP48A1 (the
	// subtraction in its pre-adder, the sum with C in its post-adder): registers 4 a b, 5 d, 6 m, 7 col
	reg [9:0] a = 10'd0, b = 10'd0, a1 = 10'd0, a2 = 10'd0;
	reg signed [17:0] d = 18'sd0;
	reg signed [35:0] m = 36'sd0;
	reg signed [47:0] col_p = 48'sd0;
	wire [9:0] col = col_p[14:5];
	// 8 c_q p_q, 9 dh, 10 mh, 11 x
	reg [9:0] c_q = 10'd0, p_q = 10'd0, p1 = 10'd0, p2 = 10'd0;
	reg signed [17:0] dh = 18'sd0;
	reg signed [35:0] mh = 36'sd0;
	reg signed [47:0] x_p = 48'sd0;
	wire [9:0] x = x_p[14:5];
	always @(posedge clk) begin
		a <= l_n[0] ? o10 : e10;
		b <= l_n[0] ? e10 : o10;
		d <= $signed({ 8'd0, b }) - $signed({ 8'd0, a });
		a1 <= a;
		m <= d * $signed({ 13'd0, fv });
		a2 <= a1;
		col_p <= $signed({ {12{m[35]}}, m }) + $signed({ 33'd0, a2, 5'd16 });
		c_q <= col;
		if (new_z[7]) p_q <= c_q;
		dh <= $signed({ 8'd0, c_q }) - $signed({ 8'd0, p_q });
		p1 <= p_q;
		mh <= dh * $signed({ 13'd0, fh_z[40 +: 5] });
		p2 <= p1;
		x_p <= $signed({ {12{mh[35]}}, mh }) + $signed({ 33'd0, p2, 5'd16 });
	end
	assign px[10*c +: 10] = x;
end endgenerate

wire [3:0] od = bayer(hx_z[2*LAT-4 +: 2], v[1:0]);
// 720 x 576: the lines of the frame are 720 of the picture, 24 black, the blank part with vs, 24 black (the lines 776 ..
// 799; the last one waits for the core as in the other modes)
wire pic;
generate
	if (HAS_720) begin : g_pic
		reg [LAT-1:1] pic_z = 0;
		always @(posedge clk) pic_z <= { pic_z[LAT-2:1], !m720 || (h > X0_720 && h <= X0_720 + 12'd960 && v < 10'd720) };
		assign pic = pic_z[LAT-1];
	end
	else begin : g_all
		assign pic = 1'b1;
	end
endgenerate
wire shown = de_z[LAT-1] && pic && mode != NONE;
always @(posedge clk) begin
	rgb <= shown ? { to6(px[29:20], od), to6(px[19:10], od), to6(px[9:0], od) } : 18'd0;
	de <= de_z[LAT-1];
	hs <= ~hs_z[LAT-1];
	vs <= ~vs_z[LAT-1];
end

endmodule
