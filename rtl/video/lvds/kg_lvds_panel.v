`timescale 1ns / 1ps
`default_nettype wire

/*
 kg_lvds_panel.v

 The panel of the Karabas Notebook (LTN097XL01-A01, 1024 x 768, 18 bits, single link LVDS) from the video of the core:
 kg_panel_scaler (its header has the numbers of a mode), the PLL and kg_lvds_tx. 100 MHz pixel clock as in the
 datasheet of the panel, 700 Mbit/s a pair: VCO 50 MHz x 14, one PLL_ADV, one BUFPLL, two BUFGs.

 clk50: from the IBUFG of the pin, shared with the PLL of the core (kg_pll IBUFG 0). on: any clock, high from SYS
 INIT 0 to the next INIT 1 (~BUSY of kg_mcu2, with CAPS bit 12): the firmware switches the supply of the panel on just before
 INIT 0 and the backlight 250 ms later, so the timing is there with or without a picture.
*/

module kg_lvds_panel #(
	parameter BITS = 8,
	parameter BANK_AW = 11,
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
	parameter M720_RING = 0,
	parameter [7:0] ORDER = 8'b11_10_01_00,
	parameter [3:0] INVERT = 4'b0000
) (
	input wire clk50,
	input wire on,

	input wire sclk,
	input wire [23:0] s_rgb,
	input wire s_de,

	output wire [3:0] lvds_p,      // D0, D1, D2, CK
	output wire [3:0] lvds_n,
	output wire locked             // the 100 MHz clock: the picture of the core is shown
);

/* verilator lint_off UNUSEDSIGNAL */
wire [5:0] pll_clk;
/* verilator lint_on UNUSEDSIGNAL */
wire pll_locked;
kg_pll #(.CLKFBOUT_MULT(14), .CLKOUT0_DIVIDE(1), .CLKOUT1_DIVIDE(7), .IBUFG(0), .BUFG_MASK(6'b000010)) pll (
	.clk_in(clk50), .rst(1'b0), .clk_out(pll_clk), .locked(pll_locked)
);
wire clk = pll_clk[1];
wire ioclk, strobe, io_lock;
BUFPLL #(.DIVIDE(7)) bufpll (.PLLIN(pll_clk[0]), .GCLK(clk), .LOCKED(pll_locked), .IOCLK(ioclk), .SERDESSTROBE(strobe), .LOCK(io_lock));

// the lock of the BUFPLL may stay high when the PLL loses its own (the errata)
wire ready = pll_locked && io_lock;
reg [2:0] reset_s = 3'b111;
always @(posedge clk or negedge ready)
	if (!ready) reset_s <= 3'b111;
	else reset_s <= { reset_s[1:0], 1'b0 };

wire on_s;
kg_sync #(.W(1)) sync_on (.clk(clk), .d(on), .q(on_s));

wire [17:0] rgb;
wire hs, vs, de;
kg_panel_scaler #(
	.BITS(BITS), .BANK_AW(BANK_AW),
	.M640_HTOT(M640_HTOT), .M640_LINES(M640_LINES), .M640_DELAY(M640_DELAY), .M640_RING(M640_RING),
	.M800_HTOT(M800_HTOT), .M800_LINES(M800_LINES), .M800_DELAY(M800_DELAY), .M800_RING(M800_RING),
	.M720_HTOT(M720_HTOT), .M720_LINES(M720_LINES), .M720_DELAY(M720_DELAY), .M720_RING(M720_RING)
) scaler (
	.sclk(sclk), .s_rgb(s_rgb), .s_de(s_de),
	.clk(clk), .rgb(rgb), .hs(hs), .vs(vs), .de(de), .locked(locked)
);

kg_lvds_tx #(.ORDER(ORDER), .INVERT(INVERT)) tx (
	.clk(clk), .ioclk(ioclk), .strobe(strobe), .reset(reset_s[2]), .on(on_s),
	.rgb(rgb), .hs(hs), .vs(vs), .de(de), .lvds_p(lvds_p), .lvds_n(lvds_n)
);

endmodule
