`timescale 1ns / 1ps

/*
 tb_kg_l2_hdd.v

 The HDD target of link v2: kg_mcu2 with target 09 (kg_l2_hdd), a model of the mcu and a model of
 ide.v / cdda_fifo.v of Minimig on the core side (task file registers, a word fifo each way, the
 requests; their registers under ce, one clock in 4 as clk7_en). Checked: no interrupt before
 HELLO, HELLO (version, caps bit 11), the command request as SYS IRQ byte 2 bit 1, STATUS flags,
 TF_WR (registers 1..6 from address 1) and TF_RD (8 words, the secondary-channel bit in the high
 byte), ST_WR, DATA_WR of 256 words in order, DATA_RD of 256 words in order (one take per word),
 CDDA_WR; every strobe is one clock with ce and with its address and data. SCK_HALF / CLK_HALF
 as in tb_kg_mcu2. Prints "tb_kg_l2_hdd: 0 errors".
*/

module tb_kg_l2_hdd;

parameter SCK_HALF = 41;     // 12 MHz sck, as the firmware
parameter CLK_HALF = 17.86;  // 28 MHz

reg clk = 1'b0;
always #(CLK_HALF) clk = ~clk;

integer errors = 0;
task check(input [255:0] what, input [63:0] got, input [63:0] want);
	if (got !== want) begin
		$display("ERROR %0s: got %h, want %h", what, got, want);
		errors = errors + 1;
	end
endtask

// ---------------- the core side: a model of ide.v ----------------
reg [1:0] ce_cnt = 2'd0;
always @(posedge clk) ce_cnt <= ce_cnt + 2'd1;
wire ce = ce_cnt == 2'd3;

reg cmd_req = 1'b0, dat_req = 1'b0, cdda_req = 1'b0, secondary = 1'b0;
wire [2:0] hdd_addr;
wire [15:0] hdd_data_out;
wire hdd_wr, hdd_status_wr, hdd_data_wr, hdd_data_rd, hdd_cdda_wr;

reg [7:0] tfr [0:7];
reg [15:0] fifo_in [0:1023];    // mcu -> core (DATA_WR)
reg [15:0] fifo_out [0:1023];   // core -> mcu (DATA_RD)
reg [15:0] cdda [0:15];
integer n_in = 0, n_out = 0, n_cdda = 0, n_st = 0;
reg [7:0] last_status = 8'h00;
wire [15:0] hdd_data_in = hdd_addr == 3'd0 ? fifo_out[n_out] : { 7'd0, secondary, tfr[hdd_addr] };

integer strobes_off_ce = 0;
always @(posedge clk) begin
	if ((hdd_wr | hdd_status_wr | hdd_data_wr | hdd_data_rd | hdd_cdda_wr) && !ce)
		strobes_off_ce = strobes_off_ce + 1;
	if (ce) begin
		if (hdd_wr) tfr[hdd_addr] <= hdd_data_out[7:0];
		if (hdd_status_wr) begin last_status <= hdd_data_out[7:0]; n_st = n_st + 1; end
		if (hdd_data_wr) begin fifo_in[n_in] <= hdd_data_out; n_in = n_in + 1; end
		if (hdd_data_rd) n_out = n_out + 1;
		if (hdd_cdda_wr) begin cdda[n_cdda] <= hdd_data_out; n_cdda = n_cdda + 1; end
	end
end

reg sck = 1'b0, mosi = 1'b0, ss = 1'b1;
wire miso, int_line;

kg_mcu2 #(.ENABLE_OSD(0), .ENABLE_HDD(1)) dut(
	.CLK(clk), .N_RESET(1'b1),
	.MCU_SCK(sck), .MCU_MOSI(mosi), .MCU_MISO(miso), .MCU_SS(ss), .MCU_INT(int_line),
	.MCU_SPI_FT_SS(1'b1), .MCU_SPI_SD2_SS(1'b1),
	.SW(), .SW_WR(), .SW_INDEX(), .SW_VALUE(), .HW_ID(), .DVI_ONLY(), .CORE_BUILD(), .FW_BUILD(),
	.BUSY(), .BTNS(), .RELOAD_REQ(1'b0), .RELOAD_CORE(8'd0),
	.KBD(), .KBD_WR(), .PS2_CODE(), .PS2_KIND(), .PS2_WR(), .MS_X(), .MS_Y(), .MS_Z(), .MS_B(),
	.MS_WR(), .JOY_L(), .JOY_R(), .JOY_WR(), .PS2_CMD(16'd0), .PS2_CMD_WR(1'b0),
	.LD_KIND(), .LD_SLOT(), .LD_SIZE(), .LD_START(), .LD_ACTIVE(), .LD_END(), .LD_ADDR(),
	.LD_DATA(), .LD_WR(), .LD_READY(1'b1),
	.OSD_WR(), .OSD_WADDR(), .OSD_WDATA(), .OSD_EN(), .OSD_FG(), .OSD_BG(), .OSD_ALPHA(),
	.OSD_PX(), .OSD_PY(), .OSD_PW(), .OSD_PH(), .OSD_PLACE(), .OSD_ZOOM(),
	.SDC_IMG_MOUNTED(), .SDC_IMG_SIZE(), .SDC_RD(8'd0), .SDC_WR(8'd0), .SDC_SECTOR(32'd0),
	.SDC_BUSY(), .SDC_DONE(), .SDC_ERROR(), .SDC_SLOT(), .SDC_BYTE_IN_STROBE(), .SDC_BYTE_ADDR(),
	.SDC_BYTE_IN_DATA(), .SDC_BYTE_OUT_DATA(8'd0), .IMG_WP(), .IMG_PHYS_WR(), .IMG_PHYS(),
	.IMG_FLUSH(), .FDD_CHNG_WR(), .FDD_CHNG(), .FDD_CHNG_REQ(1'b0), .FDD_CHNG_DS(2'd0), .IMG_ACTIVE(),
	.PORT_OUT_DATA(), .PORT_OUT_WR(), .PORT_OUT_READY(4'b1111),
	.PORT_IN_DATA(32'd0), .PORT_IN_WR(4'd0), .PORT_IN_FULL(), .PORT_CFG(128'd0),
	.PORT_STAT(), .PORT_STAT_WR(),
	.RPC_A(11'd0), .RPC_WE(1'b0), .RPC_WD(8'd0), .RPC_RD(),
	.HDD_CE(ce), .HDD_CMD_REQ(cmd_req), .HDD_DAT_REQ(dat_req), .HDD_CDDA_REQ(cdda_req),
	.HDD_DATA_IN(hdd_data_in), .HDD_ADDR(hdd_addr), .HDD_DATA_OUT(hdd_data_out), .HDD_WR(hdd_wr),
	.HDD_STATUS_WR(hdd_status_wr), .HDD_DATA_WR(hdd_data_wr), .HDD_DATA_RD(hdd_data_rd),
	.HDD_CDDA_WR(hdd_cdda_wr),
	.RTC_A(8'd0), .RTC_DI(8'd0), .RTC_DO(), .RTC_CS(1'b0), .RTC_WR_N(1'b1),
	.MATRIX_CMD(24'd0), .MATRIX_CMD_WR(1'b0), .DEBUG_ADDR(16'd0), .DEBUG_DATA(16'd0),
	.FT_SPI_ON(), .FT_VGA_ON(), .FT_RESET(), .FT_SCK(), .FT_MOSI(), .FT_MISO(1'b1), .FT_CS_N(),
	.SD2_SCK(), .SD2_MOSI(), .SD2_MISO(1'b1), .SD2_CS_N()
);

// ---------------- the mcu ----------------
reg [7:0] tx [0:1100];
reg [7:0] rx [0:1100];

task xbyte(input [7:0] b, output [7:0] r);
	integer i;
	begin
		for (i = 7; i >= 0; i = i - 1) begin
			mosi = b[i];
			#(SCK_HALF); sck = 1'b1; r[i] = miso;
			#(SCK_HALF); sck = 1'b0;
		end
	end
endtask

task packet(input integer len);
	integer i;
	reg [7:0] r;
	begin
		ss = 1'b0; #(SCK_HALF);
		for (i = 0; i < len; i = i + 1) begin
			xbyte(tx[i], r);
			rx[i] = r;
		end
		#(SCK_HALF); ss = 1'b1; #500;
	end
endtask

task clear_tx;
	integer i;
	for (i = 0; i < 1100; i = i + 1) tx[i] = 8'h00;
endtask

// SYS IRQ: T C ack Z p0 p1 (ack 0)
task sys_irq(output [15:0] p);
	begin
		clear_tx; tx[0] = 8'h00; tx[1] = 8'h01;
		packet(6);
		p = { rx[5], rx[4] };
	end
endtask

// STATUS of target 09: T C Z flags
task hdd_status(output [7:0] f);
	begin
		clear_tx; tx[0] = 8'h09; tx[1] = 8'h02;
		packet(4);
		f = rx[3];
	end
endtask

integer i;
reg [15:0] p;
reg [7:0] f;
reg [15:0] w;

initial begin
	for (i = 0; i < 8; i = i + 1) tfr[i] = 8'h00;
	for (i = 0; i < 1024; i = i + 1) fifo_out[i] = 16'hA000 + i * 7;
	#2000;

	// SYS STATUS: T C Z 'K' 'G' 2 caps lo caps hi (payload positions 4 / 5)
	clear_tx; tx[0] = 8'h00; tx[1] = 8'h00;
	packet(8);
	check("caps bit 11", rx[7] & 8'h08, 8'h08);

	// the coldboot cause of SYS: IRQ_SRC (T C Z causes) clears it, as the firmware at the start
	clear_tx; tx[0] = 8'h00; tx[1] = 8'h02;
	packet(4);
	#1000;
	check("int idle", int_line, 1'b0);

	// a command before HELLO: no interrupt
	cmd_req = 1'b1;
	#3000;
	check("no int before HELLO", int_line, 1'b0);

	// HELLO: T C fwver Z version
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h01; tx[2] = 8'h05;
	packet(5);
	check("HELLO version", rx[4], 8'h01);
	#1000;
	check("int after HELLO", int_line, 1'b1);
	sys_irq(p);
	check("SYS IRQ bit 9", p & 16'hFFFE, 16'h0200);
	hdd_status(f);
	check("STATUS cmd", f, 8'h81);

	// TF_WR: T C addr r1..r6
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h04; tx[2] = 8'h01;
	for (i = 0; i < 6; i = i + 1) tx[3 + i] = 8'h11 * (i + 1);
	packet(9);
	#1000;
	for (i = 1; i < 7; i = i + 1) check("TF_WR register", tfr[i], 8'h11 * i);
	check("TF_WR reg 0 kept", tfr[0], 8'h00);

	// TF_RD: T C Z, 8 words high first
	tfr[7] = 8'hEC; secondary = 1'b1;
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h03;
	packet(3 + 16);
	check("TF_RD reg 0 = fifo head", { rx[3], rx[4] }, fifo_out[0]);
	for (i = 1; i < 8; i = i + 1) check("TF_RD reg", { rx[3 + 2 * i], rx[4 + 2 * i] }, { 7'd0, 1'b1, tfr[i] });
	check("TF_RD takes nothing", n_out, 0);
	secondary = 1'b0;

	// ST_WR
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h05; tx[2] = 8'h58;
	packet(3);
	#1000;
	check("ST_WR", last_status, 8'h58);
	check("ST_WR once", n_st, 1);

	// DATA_WR: 256 words
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h06;
	for (i = 0; i < 256; i = i + 1) begin tx[2 + 2 * i] = 8'h30 + i; tx[3 + 2 * i] = 8'hC0 ^ i; end
	packet(2 + 512);
	#1000;
	check("DATA_WR count", n_in, 256);
	for (i = 0; i < 256; i = i + 1) begin
		w[15:8] = 8'h30 + i; w[7:0] = 8'hC0 ^ i;
		check("DATA_WR word", fifo_in[i], w);
	end

	// DATA_RD: 256 words
	cmd_req = 1'b0; dat_req = 1'b1;
	#1000;
	sys_irq(p);
	check("SYS IRQ dat", p & 16'hFFFE, 16'h0200);
	hdd_status(f);
	check("STATUS dat", f, 8'h82);
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h07; tx[2] = 8'h00; tx[3] = 8'h01;   // 256 words
	packet(5 + 512);
	#1000;
	check("DATA_RD takes", n_out, 256);
	for (i = 0; i < 256; i = i + 1) check("DATA_RD word", { rx[5 + 2 * i], rx[6 + 2 * i] }, fifo_out[i]);
	// a short one: 3 words, the packet 2 bytes longer
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h07; tx[2] = 8'h03;
	packet(5 + 8);
	#1000;
	check("DATA_RD 3 takes", n_out, 259);
	for (i = 0; i < 3; i = i + 1) check("DATA_RD 3 word", { rx[5 + 2 * i], rx[6 + 2 * i] }, fifo_out[256 + i]);
	dat_req = 1'b0;
	#1000;
	check("int off", int_line, 1'b0);

	// CDDA_WR: 8 words, cdda_req in STATUS without an interrupt
	cdda_req = 1'b1;
	#1000;
	check("cdda no int", int_line, 1'b0);
	hdd_status(f);
	check("STATUS cdda", f, 8'h84);
	clear_tx; tx[0] = 8'h09; tx[1] = 8'h08;
	for (i = 0; i < 16; i = i + 1) tx[2 + i] = 8'h5A + i;
	packet(18);
	#1000;
	check("CDDA count", n_cdda, 8);
	for (i = 0; i < 8; i = i + 1) begin
		w[15:8] = 8'h5A + 2 * i; w[7:0] = 8'h5B + 2 * i;
		check("CDDA word", cdda[i], w);
	end

	check("strobes off ce", strobes_off_ce, 0);
	$display("tb_kg_l2_hdd: %0d errors", errors);
	$finish;
end

endmodule
