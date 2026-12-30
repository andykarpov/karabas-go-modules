#!/bin/bash
# kg_mcu2 (MCU link v2) with Icarus Verilog (also in the CI): tb_kg_mcu2.v, a model of the mcu,
# at 16 and 32 MHz sck, with the bytes back to back (a DMA transfer) and with gaps between them,
# the core clock at 28 MHz, plus 32 MHz sck with a 12.5 MHz core clock, and fast core clocks against a slow
# sck (65 MHz / 16 and 8 MHz, 125 MHz / 16 MHz: the answer register written before its load, fixed 2026-11-13). Each prints "0 errors".
set -e
cd "$(dirname "$0")"
M=$(cd ../.. && pwd)
mkdir -p ../build/kg_mcu2
cd ../build/kg_mcu2
K="$M/rtl/mcu/kg_mcu2.v $M/rtl/mcu/kg_l2_link.v $M/rtl/mcu/kg_l2_sys.v $M/rtl/mcu/kg_l2_hid.v $M/rtl/mcu/kg_l2_load.v $M/rtl/mcu/kg_l2_osd.v $M/rtl/mcu/kg_l2_img.v $M/rtl/mcu/kg_l2_port.v $M/rtl/mcu/kg_l2_rtc.v $M/rtl/mcu/kg_l2_aux.v $M/rtl/mcu/kg_l2_rpc.v $M/rtl/mcu/kg_l2_hdd.v $M/rtl/mem/kg_sdpram.v $M/rtl/mem/kg_tdpram.v $M/rtl/mem/kg_dist_sdpram.v"
for cfg in "31 0 17.86" "16 0 17.86" "31 300 17.86" "16 300 17.86" "16 0 40" "31 0 7.69" "31 0 4" "62 0 7.69" "8 0 7.69"; do
	set -- $cfg
	iverilog -g2001 -Wall -Wno-timescale -Ptb_kg_mcu2.SCK_HALF=$1 -Ptb_kg_mcu2.GAP=$2 -Ptb_kg_mcu2.CLK_HALF=$3 \
		-o tb_kg_mcu2.vvp "$M/sim/mcu/tb_kg_mcu2.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
	vvp -n tb_kg_mcu2.vvp > tb_kg_mcu2.log
	grep -E "ERROR|tb_kg_mcu2:" tb_kg_mcu2.log | sed "s/^/kg_mcu2: /"
	grep -q "tb_kg_mcu2: 0 errors" tb_kg_mcu2.log
done

# the file mounter: kg_mcu2 target 03 (kg_l2_img) against a model of a drive (sdc_*)
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_img.vvp "$M/sim/mcu/tb_kg_l2_img.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_img.vvp > tb_kg_l2_img.log
grep -E "ERROR|tb_kg_l2_img:" tb_kg_l2_img.log | sed "s/^/kg_l2_img: /"
grep -q "tb_kg_l2_img: 0 errors" tb_kg_l2_img.log

# the backup RAM on link v2: kg_bk_ram (LINK 2) on the mounter of kg_mcu2, IMG EVENT kinds 4 and 3
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_bk_ram2.vvp "$M/sim/mcu/tb_kg_bk_ram2.v" "$M/rtl/mcu/kg_bk_ram.v" \
	"$M/rtl/mcu/img_sdc.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_bk_ram2.vvp > tb_kg_bk_ram2.log
grep -E "ERROR|tb_kg_bk_ram2:" tb_kg_bk_ram2.log | sed "s/^/kg_bk_ram2: /"
grep -q "tb_kg_bk_ram2: 0 errors" tb_kg_bk_ram2.log
# the same with blocks of 2 sectors (SBITS 7, 100 sectors)
iverilog -g2001 -Wall -Wno-timescale -DBIG -o tb_kg_bk_ram2b.vvp "$M/sim/mcu/tb_kg_bk_ram2.v" "$M/rtl/mcu/kg_bk_ram.v" \
	"$M/rtl/mcu/img_sdc.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_bk_ram2b.vvp > tb_kg_bk_ram2b.log
grep -E "ERROR|tb_kg_bk_ram2:" tb_kg_bk_ram2b.log | sed "s/^/kg_bk_ram2 blocks: /"
grep -q "tb_kg_bk_ram2: 0 errors" tb_kg_bk_ram2b.log

# the byte streams: kg_mcu2 target 05 (kg_l2_port), all four ports
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_port.vvp "$M/sim/mcu/tb_kg_l2_port.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_port.vvp > tb_kg_l2_port.log
grep -E "ERROR|tb_kg_l2_port:" tb_kg_l2_port.log | sed "s/^/kg_l2_port: /"
grep -q "tb_kg_l2_port: 0 errors" tb_kg_l2_port.log

# RPC: kg_mcu2 target 08 (kg_l2_rpc), the mailbox of the calls of a core to the firmware
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_rpc.vvp "$M/sim/mcu/tb_kg_l2_rpc.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' -e 'dangling input port' || true
vvp -n tb_kg_l2_rpc.vvp > tb_kg_l2_rpc.log
grep -E "ERROR|tb_kg_l2_rpc:" tb_kg_l2_rpc.log | sed "s/^/kg_l2_rpc: /"
grep -q "tb_kg_l2_rpc: 0 errors" tb_kg_l2_rpc.log

# RTC and AUX: kg_mcu2 targets 06 / 07 (kg_l2_rtc, kg_l2_aux)
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_rtc_aux.vvp "$M/sim/mcu/tb_kg_l2_rtc_aux.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_rtc_aux.vvp > tb_kg_l2_rtc_aux.log
grep -E "ERROR|tb_kg_l2_rtc_aux:" tb_kg_l2_rtc_aux.log | sed "s/^/kg_l2_rtc_aux: /"
grep -q "tb_kg_l2_rtc_aux: 0 errors" tb_kg_l2_rtc_aux.log

# RTC with COALESCE: no write of the core lost (a burst of 150, SET over pending registers, random writes
# against GET / SET at random times, a write in the clock of the scanner's take)
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_rtc_coalesce.vvp "$M/sim/mcu/tb_kg_l2_rtc_coalesce.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_rtc_coalesce.vvp > tb_kg_l2_rtc_coalesce.log
grep -E "ERROR|tb_kg_l2_rtc_coalesce:" tb_kg_l2_rtc_coalesce.log | sed "s/^/kg_l2_rtc_coalesce: /"
grep -q "tb_kg_l2_rtc_coalesce: 0 errors" tb_kg_l2_rtc_coalesce.log

# RTC with a deep fifo and long write strobes: the NVRAM save of the tsconf BIOS (57 registers), a full fifo
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_rtc_burst.vvp "$M/sim/mcu/tb_kg_l2_rtc_burst.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_rtc_burst.vvp > tb_kg_l2_rtc_burst.log
grep -E "ERROR|tb_kg_l2_rtc_burst:" tb_kg_l2_rtc_burst.log | sed "s/^/kg_l2_rtc_burst: /"
grep -q "tb_kg_l2_rtc_burst: 0 errors" tb_kg_l2_rtc_burst.log

# the bitmap OSD: kg_mcu2 target 02 + kg_l2_osd_overlay over an 800 x 600 picture (about a minute)
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_osd.vvp "$M/sim/video/tb_kg_l2_osd.v" $K \
	"$M/rtl/video/osd/kg_l2_osd_overlay.v" 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_osd.vvp > tb_kg_l2_osd.log
grep -E "ERROR|tb_kg_l2_osd:" tb_kg_l2_osd.log | sed "s/^/kg_l2_osd: /"
grep -q "tb_kg_l2_osd: 0 errors" tb_kg_l2_osd.log

# the activity icons in a column at the right edge, no box (kg_l2_osd_overlay alone, a few seconds)
iverilog -g2001 -Wall -Wno-timescale -o tb_kg_l2_osd_icons.vvp "$M/sim/video/tb_kg_l2_osd_icons.v" \
	"$M/rtl/video/osd/kg_l2_osd_overlay.v" "$M/rtl/mem/kg_sdpram.v" 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' || true
vvp -n tb_kg_l2_osd_icons.vvp > tb_kg_l2_osd_icons.log
grep -E "ERROR|tb_kg_l2_osd_icons:" tb_kg_l2_osd_icons.log | sed "s/^/kg_l2_osd_icons: /"
grep -q "tb_kg_l2_osd_icons: 0 errors" tb_kg_l2_osd_icons.log

# HDD: kg_mcu2 target 09 (kg_l2_hdd), the IDE drive of the MiST scheme
"$M/sim/mcu/run_kg_l2_hdd_sim.sh"
