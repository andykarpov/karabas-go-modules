`timescale 1ns / 1ps
`default_nettype wire

/*
 kg_lvds_tx.v

 Single link LVDS of an 18-bit panel: three data pairs and the clock, 7 bits a pixel clock, OSERDES2 in SDR
 (Spartan-6; master + slave for 7 bits). ioclk (7 x clk) and strobe come from a BUFPLL in the bank of the
 pins. The bits of a pixel clock in the order they are sent:
   lane 0      G0 R5 R4 R3 R2 R1 R0
   lane 1      B1 B0 G5 G4 G3 G2 G1
   lane 2      DE VS HS B5 B4 B3 B2
   lane 3, CK  1  1  0  0  0  1  1
 ORDER: the lane on each pair of pins, 2 bits a pair, pair 0 in bits 1:0. INVERT: a bit for each pair with p and
 n swapped. Both for a cable that is wired in another way than the board.
 on = 0: the pairs are high impedance (a panel without its supply must not be driven).
*/

module kg_lvds_tx #(
	parameter [7:0] ORDER = 8'b11_10_01_00,
	parameter [3:0] INVERT = 4'b0000
) (
	input wire clk,
	input wire ioclk,
	input wire strobe,
	input wire reset,              // clk
	input wire on,                 // clk

	input wire [17:0] rgb,         // { r, g, b }
	input wire hs,
	input wire vs,
	input wire de,

	output wire [3:0] lvds_p,
	output wire [3:0] lvds_n
);

wire [5:0] r = rgb[17:12];
wire [5:0] g = rgb[11:6];
wire [5:0] b = rgb[5:0];

// bit 0 of a lane is sent first
wire [27:0] lanes = {
	7'b1100011,
	b[2], b[3], b[4], b[5], hs, vs, de,
	g[1], g[2], g[3], g[4], g[5], b[0], b[1],
	r[0], r[1], r[2], r[3], r[4], r[5], g[0]
};

reg off = 1'b1;
always @(posedge clk) off <= ~on;

genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : g_pair
	localparam [1:0] LANE = ORDER[2*i +: 2];
	reg [6:0] w = 7'd0;
	always @(posedge clk) w <= lanes[7*LANE +: 7] ^ {7{INVERT[i]}};

	wire oq, tq, m_d, m_t, s_d, s_t;
	OSERDES2 #(
		.DATA_WIDTH(7), .DATA_RATE_OQ("SDR"), .DATA_RATE_OT("SDR"), .SERDES_MODE("MASTER"), .OUTPUT_MODE("SINGLE_ENDED")
	) master (
		.OQ(oq), .TQ(tq), .OCE(1'b1), .TCE(1'b1), .CLK0(ioclk), .CLK1(1'b0), .IOCE(strobe), .RST(reset), .CLKDIV(clk),
		.D4(1'b0), .D3(w[6]), .D2(w[5]), .D1(w[4]), .T4(off), .T3(off), .T2(off), .T1(off), .TRAIN(1'b0),
		.SHIFTIN1(1'b1), .SHIFTIN2(1'b1), .SHIFTIN3(s_d), .SHIFTIN4(s_t),
		.SHIFTOUT1(m_d), .SHIFTOUT2(m_t), .SHIFTOUT3(), .SHIFTOUT4()
	);
	OSERDES2 #(
		.DATA_WIDTH(7), .DATA_RATE_OQ("SDR"), .DATA_RATE_OT("SDR"), .SERDES_MODE("SLAVE"), .OUTPUT_MODE("SINGLE_ENDED")
	) slave (
		.OQ(), .TQ(), .OCE(1'b1), .TCE(1'b1), .CLK0(ioclk), .CLK1(1'b0), .IOCE(strobe), .RST(reset), .CLKDIV(clk),
		.D4(w[3]), .D3(w[2]), .D2(w[1]), .D1(w[0]), .T4(off), .T3(off), .T2(off), .T1(off), .TRAIN(1'b0),
		.SHIFTIN1(m_d), .SHIFTIN2(m_t), .SHIFTIN3(1'b1), .SHIFTIN4(1'b1),
		.SHIFTOUT1(), .SHIFTOUT2(), .SHIFTOUT3(s_d), .SHIFTOUT4(s_t)
	);
	OBUFTDS obuf (.I(oq), .T(tq), .O(lvds_p[i]), .OB(lvds_n[i]));
end endgenerate

endmodule
