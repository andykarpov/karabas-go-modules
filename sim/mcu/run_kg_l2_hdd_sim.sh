#!/bin/bash
# kg_mcu2 target 09 HDD (kg_l2_hdd) with Icarus Verilog: tb_kg_l2_hdd.v at 12 MHz sck (the firmware) and
# 32 MHz sck, the core clock at 28 MHz. Each prints "0 errors".
set -e
cd "$(dirname "$0")"
M=$(cd ../.. && pwd)
mkdir -p ../build/kg_l2_hdd
cd ../build/kg_l2_hdd
K="$M/rtl/mcu/kg_mcu2.v $M/rtl/mcu/kg_l2_link.v $M/rtl/mcu/kg_l2_sys.v $M/rtl/mcu/kg_l2_hid.v $M/rtl/mcu/kg_l2_load.v $M/rtl/mcu/kg_l2_osd.v $M/rtl/mcu/kg_l2_img.v $M/rtl/mcu/kg_l2_port.v $M/rtl/mcu/kg_l2_rtc.v $M/rtl/mcu/kg_l2_aux.v $M/rtl/mcu/kg_l2_rpc.v $M/rtl/mcu/kg_l2_hdd.v $M/rtl/mem/kg_sdpram.v $M/rtl/mem/kg_tdpram.v $M/rtl/mem/kg_dist_sdpram.v"
for cfg in "41 17.86" "16 17.86"; do
	set -- $cfg
	iverilog -g2001 -Wall -Wno-timescale -Ptb_kg_l2_hdd.SCK_HALF=$1 -Ptb_kg_l2_hdd.CLK_HALF=$2 \
		-o tb_kg_l2_hdd.vvp "$M/sim/mcu/tb_kg_l2_hdd.v" $K 2>&1 | grep -v -e 'warning: Port' -e 'warning: .* implicitly' -e 'dangling input port' || true
	vvp -n tb_kg_l2_hdd.vvp > tb_kg_l2_hdd.log
	grep -E "ERROR|tb_kg_l2_hdd:" tb_kg_l2_hdd.log | head -20 | sed "s/^/kg_l2_hdd sck_half $1: /"
	grep -q "tb_kg_l2_hdd: 0 errors" tb_kg_l2_hdd.log
done
