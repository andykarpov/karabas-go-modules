`timescale 1ns / 1ps

/*
 tb_kg_l2_rtc_burst.v

 kg_l2_rtc as tsconf has it (kg_mcu2 RTC_FIFO_AW 8, RTC_WR_EDGE 1, RTC_SEND_LIMIT F0): the BIOS
 saves its NVRAM, 57 registers from B0 in a loop of 87 clocks of the Z80, each write a clock of the
 Z80 long (8 / 4 / 2 clocks at 3.5 / 7 / 14 MHz); the mcu does what the firmware does (GET, at most
 8 pairs, then the time of the EEPROM writes, 1 ms a cell here, 5 ms at most on the board):
 - every register once, in order, with its value, at most 8 a GET;
 - a full fifo: 300 writes without a GET, the first 256 come, the rest is lost, the fifo goes on.
 With -Ptb_kg_l2_rtc_burst.FIFO_AW=3 or .WR_EDGE=0 it fails.
 Prints "tb_kg_l2_rtc_burst: 0 errors".
*/

module tb_kg_l2_rtc_burst;

parameter FIFO_AW = 8;
parameter WR_EDGE = 1;

reg clk = 1'b0;      // 28 MHz
always #17.86 clk = ~clk;

integer errors = 0;
task check(input [255:0] what, input [63:0] got, input [63:0] want);
	if (got !== want) begin
		$display("ERROR %0s: got %h, want %h", what, got, want);
		errors = errors + 1;
	end
endtask

reg sck = 1'b0, mosi = 1'b0, ss = 1'b1;
wire miso, int_line;

reg [7:0] rtc_a = 8'd0, rtc_di = 8'd0;
reg rtc_cs = 1'b0, rtc_wr_n = 1'b1;
wire [7:0] rtc_do;

kg_mcu2 #(.ENABLE_OSD(0), .ENABLE_RTC(1), .RTC_SKIP_0D(0), .RTC_SEND_LIMIT(8'hF0),
	.RTC_FIFO_AW(FIFO_AW), .RTC_WR_EDGE(WR_EDGE)) dut(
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
	.PORT_OUT_DATA(), .PORT_OUT_WR(), .PORT_OUT_READY(4'd0), .PORT_IN_DATA(32'd0), .PORT_IN_WR(4'd0),
	.PORT_IN_FULL(), .PORT_CFG(128'd0), .PORT_STAT(), .PORT_STAT_WR(),
	.RTC_A(rtc_a), .RTC_DI(rtc_di), .RTC_DO(rtc_do), .RTC_CS(rtc_cs), .RTC_WR_N(rtc_wr_n),
	.MATRIX_CMD(24'd0), .MATRIX_CMD_WR(1'b0), .DEBUG_ADDR(16'd0), .DEBUG_DATA(16'd0),
	.FT_SPI_ON(), .FT_VGA_ON(), .FT_RESET(), .FT_SCK(), .FT_MOSI(), .FT_MISO(1'b1), .FT_CS_N(),
	.SD2_SCK(), .SD2_MOSI(), .SD2_MISO(1'b1), .SD2_CS_N()
);

// ---------------- the mcu: SPI packets, one at a time (sem)

reg [7:0] tx [0:1023];
reg [7:0] rx [0:1023];
reg mcu_lock = 1'b0;

task xbyte(input [7:0] b, output [7:0] r);
	integer i;
	begin
		for (i = 7; i >= 0; i = i - 1) begin
			mosi = b[i];
			#16; sck = 1'b1; r[i] = miso;
			#16; sck = 1'b0;
		end
	end
endtask

task packet(input integer len);
	integer i;
	reg [7:0] r;
	begin
		ss = 1'b0; #16;
		for (i = 0; i < len; i = i + 1) begin
			xbyte(tx[i], r);
			rx[i] = r;
		end
		#16; ss = 1'b1; #1000;
	end
endtask

integer got = 0, gets = 0;
reg [7:0] base = 8'hB0;
reg [7:0] key = 8'h5A;

// GET as v2_rtc_event: the pairs must be registers base + 0, 1, 2 ... in order
task mcu_get;
	integer i, k;
	begin
		tx[0] = 8'h06; tx[1] = 8'h02;
		for (i = 2; i < 20; i = i + 1) tx[i] = 8'h00;
		packet(20);
		gets = gets + 1;
		if (rx[3] == 0 || rx[3] > 8) begin
			$display("ERROR GET count %0d", rx[3]);
			errors = errors + 1;
		end
		for (k = 0; k < rx[3] && k < 8; k = k + 1) begin
			check("register", rx[4 + 2 * k], (base + got) & 8'hFF);
			check("value", rx[5 + 2 * k], ((base + got) & 8'hFF) ^ key);
			got = got + 1;
		end
	end
endtask

task irq_bits(output [7:0] bits);
	begin
		tx[0] = 8'h00; tx[1] = 8'h01; tx[2] = 8'h00; tx[3] = 8'h00; tx[4] = 8'h00;
		packet(5);
		bits = rx[4];
	end
endtask

// a write of w clocks, the next one after per clocks
task core_wr(input [7:0] a, input integer w, input integer per);
	begin
		@(posedge clk); rtc_a <= a; rtc_di <= a ^ key; rtc_cs <= 1'b1; rtc_wr_n <= 1'b0;
		repeat (w) @(posedge clk);
		rtc_wr_n <= 1'b1;
		repeat (per - w - 1) @(posedge clk);
	end
endtask

integer i, w, g0;
reg [7:0] b;
reg done;
initial begin
	#2000;
	tx[0] = 8'h00; tx[1] = 8'h05; tx[2] = 8'h00; packet(3); // INIT done (busy off)

	for (w = 8; w >= 2; w = w / 2) begin
		got = 0;
		key = key + 8'h11;
		done = 1'b0;
		fork
			begin
				for (i = 0; i < 57; i = i + 1) core_wr(base + i, w, 87 * w);
				done = 1'b1;
			end
			begin : mcu
				reg last;
				last = 1'b0;
				while (!last) begin
					last = done;
					irq_bits(b);
					if (b[6]) begin
						last = 1'b0;
						g0 = got;
						mcu_get;
						#((got - g0) * 1000000);
					end
					else #20000;
				end
			end
		join
		check("the registers of the BIOS", got, 57);
	end

	// a full fifo: the registers 40..BF again and again
	base = 8'h40;
	got = 0;
	for (i = 0; i < 300; i = i + 1) core_wr(8'h40 + (i % 128), 2, 8);
	irq_bits(b);
	while (b[6] && got < 400) begin
		base = got < 128 ? 8'h40 : got < 256 ? 8'hC0 : 8'h40;
		mcu_get;
		irq_bits(b);
	end
	check("a full fifo", got, 256);
	base = 8'hB0; got = 0;
	core_wr(8'hB0, 2, 20);
	irq_bits(b); check("irq after a full fifo", b[6], 1);
	mcu_get;
	check("after a full fifo", got, 1);

	$display("tb_kg_l2_rtc_burst: %0d errors", errors);
	$finish;
end

endmodule
