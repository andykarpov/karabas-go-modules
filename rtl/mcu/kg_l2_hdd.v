`timescale 1ns / 1ps
`default_nettype wire

/*
 kg_l2_hdd.v

 Target 09 HDD of MCU link v2 (karabas-go-firmware docs/link_v2.md 5.10): the IDE drive of the
 MiST scheme. The core holds the task file, the status and the sector fifo (ide.v of Minimig,
 MinimigAGA-MiST-TC64), the firmware runs the ATA / ATAPI commands (hdd.c of mist-firmware) on
 the image file. This target is the SPI command set of the MiST io controller for that
 (paula_floppy.v of Minimig, CMD_IDE_* of hdd.h) moved onto the link:

   01 HELLO    fw version, Z, version              enables the irq
   02 STATUS   Z, flags: bit 0 command request (hdd_cmd_req = BSY), bit 1 data request
               (hdd_dat_req: a pio out block is in the fifo), bit 2 cdda request (hdd_cdda_req:
               the cd audio fifo has room), bit 7 enabled
   03 TF_RD    Z, 8 words, high byte first: hdd_data_in with hdd_addr 0..7 (as CMD_IDE_REGS_RD:
               high byte { 7'b0, the secondary channel }, low byte the register; word 0 is the
               head of the fifo, not taken)
   04 TF_WR    address, bytes: register address, address + 1, ... (CMD_IDE_REGS_WR)
   05 ST_WR    status (CMD_IDE_STATUS_WR)
   06 DATA_WR  words, high byte first: into the fifo (CMD_IDE_DATA_WR)
   07 DATA_RD  count (2, words), Z, words, high byte first: out of the fifo (CMD_IDE_DATA_RD);
               a word is taken with the request of its low byte, at most count of them (the link
               asks for two positions past the end of a packet)
   08 CDDA_WR  words, high byte first: into the cd audio fifo (CMD_IDE_CDDA_WR)
 irq: a command request or a data request, after HELLO (the cdda request is polled by the
 firmware while it plays, as on MiST).

 Core side: the hdd_* signals of ide.v / cdda_fifo.v. Their registers run under the clock
 enable ce (clk7_en of Minimig): every strobe here is one clock with ce, hdd_addr and
 hdd_data_out are held from the byte until then. A strobe waits at most one ce period (4 clocks);
 the next byte of the link comes a byte time later (8 sck periods: 19 clocks at 12 MHz sck and
 28 MHz), so the strobes never overlap. DATA_RD: the request of a position comes with the byte two
 positions before it, so the word taken with the request of its low byte is in the fifo head a
 byte time before the request of the next high byte.
*/

module kg_l2_hdd #(
	parameter [7:0] VERSION = 8'd1
) (
	input wire clk,
	input wire reset,

	input wire sel,
	input wire stb,
	input wire [7:0] cmd,
	input wire [9:0] n,
	input wire [7:0] d,
	input wire rq,
	input wire [9:0] rq_m,
	output reg [7:0] q,
	output wire irq,

	input wire ce,                    // the clock enable of the hdd registers (clk7_en)
	input wire hdd_cmd_req,
	input wire hdd_dat_req,
	input wire hdd_cdda_req,
	output reg [2:0] hdd_addr,
	output reg [15:0] hdd_data_out = 16'd0,
	input wire [15:0] hdd_data_in,
	output wire hdd_wr,
	output wire hdd_status_wr,
	output wire hdd_data_wr,
	output wire hdd_data_rd,
	output wire hdd_cdda_wr
);

reg enabled = 1'b0;
/* verilator lint_off UNUSEDSIGNAL */ // kept for a later protocol change, no use yet
reg [7:0] fw_ver = 8'd0;
/* verilator lint_on UNUSEDSIGNAL */

assign irq = enabled & (hdd_cmd_req | hdd_dat_req);

// ---------------- strobes: one clock with ce ----------------

reg p_wr = 1'b0, p_st = 1'b0, p_dwr = 1'b0, p_drd = 1'b0, p_cdda = 1'b0;
assign hdd_wr = p_wr & ce;
assign hdd_status_wr = p_st & ce;
assign hdd_data_wr = p_dwr & ce;
assign hdd_data_rd = p_drd & ce;
assign hdd_cdda_wr = p_cdda & ce;

reg [2:0] wr_addr = 3'd0;     // the register of a pending TF_WR
reg [7:0] hi = 8'd0;          // the high byte of a word in
reg [9:0] rd_cnt = 10'd0;     // DATA_RD: the words to take

// the address: a pending register write, else the register a TF_RD answers now, else 0 (the
// fifo for DATA_RD)
wire rd_tf = sel && cmd == 8'h03;
/* verilator lint_off UNUSEDSIGNAL */ // only the register index bits [3:1] are used
wire [9:0] rq_w = rq_m - 10'd1;   // TF_RD: positions 1, 2 = register 0; 3, 4 = register 1; ...
/* verilator lint_on UNUSEDSIGNAL */
always @(*) begin
	if (p_wr)
		hdd_addr = wr_addr;
	else if (rd_tf && rq_m != 10'd0)
		hdd_addr = rq_w[3:1];
	else
		hdd_addr = 3'd0;
end

// ---------------- answers (combinational on rq_m) ----------------

always @(*) begin
	q = 8'h00;
	if (sel)
		case (cmd)
			8'h01: if (rq_m == 10'd2) q = VERSION;
			8'h02: if (rq_m == 10'd1) q = { enabled, 4'd0, hdd_cdda_req, hdd_dat_req, hdd_cmd_req };
			8'h03:
				if (rq_m != 10'd0)
					q = rq_m[0] ? hdd_data_in[15:8] : hdd_data_in[7:0];
			8'h07:
				if (rq_m > 10'd2)
					q = rq_m[0] ? hdd_data_in[15:8] : hdd_data_in[7:0];
			default: ;
		endcase
end

// ---------------- link side ----------------

always @(posedge clk) begin
	if (ce) begin
		p_wr <= 1'b0;
		p_st <= 1'b0;
		p_dwr <= 1'b0;
		p_drd <= 1'b0;
		p_cdda <= 1'b0;
	end

	if (sel && stb)
		case (cmd)
			8'h01: if (n == 10'd0) begin
				fw_ver <= d;
				enabled <= 1'b1;
			end
			8'h04: begin
				if (n == 10'd0)
					wr_addr <= d[2:0];
				else begin
					if (n != 10'd1)
						wr_addr <= wr_addr + 3'd1;
					hdd_data_out <= { 8'h00, d };
					p_wr <= 1'b1;
				end
			end
			8'h05: if (n == 10'd0) begin
				hdd_data_out <= { 8'h00, d };
				p_st <= 1'b1;
			end
			8'h07: begin
				if (n == 10'd0) rd_cnt[7:0] <= d;
				if (n == 10'd1) rd_cnt[9:8] <= d[1:0];
			end
			8'h06, 8'h08: begin
				if (!n[0])
					hi <= d;
				else begin
					hdd_data_out <= { hi, d };
					if (cmd == 8'h06)
						p_dwr <= 1'b1;
					else
						p_cdda <= 1'b1;
				end
			end
			default: ;
		endcase

	// DATA_RD: word k is at positions 3 + 2k (high) and 4 + 2k (low); it is taken with the request
	// of its low byte, while k < count
	if (sel && rq && cmd == 8'h07 && rq_m >= 10'd4 && !rq_m[0] && ((rq_m - 10'd4) >> 1) < rd_cnt)
		p_drd <= 1'b1;

	if (reset)
		enabled <= 1'b0;
end

endmodule
