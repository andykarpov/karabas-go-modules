#!/bin/bash
# The LVDS panel (Verilator for the frames, Icarus Verilog for the serializers, python3):
# - panel_ref.py numbers: the frame, delay and ring of each mode, with their reserve;
# - tb_panel_scaler: kg_panel_scaler in the modes of the cores, each pixel against the model of panel_ref.py, the
#   timing of the panel, black frames without a video;
# - tb_lvds_tx: kg_lvds_tx on the OSERDES2 of the unisims, received bit by bit; tb_lvds_panel: kg_lvds_panel with its
#   PLL (both only with ISE).
set -e
cd "$(dirname "$0")"
M=$(cd ../.. && pwd)
mkdir -p ../build/video
cd ../build/video
R="python3 $M/sim/video/panel_ref.py"

$R numbers
$R test 640 480 p640.hex
$R test 800 600 p800.hex
$R test 720 576 p720.hex
SRC="$M/sim/video/tb_panel_scaler.v $M/rtl/video/lvds/kg_panel_scaler.v $M/rtl/mem/kg_sdpram.v $M/rtl/ctl/kg_sync.v"
run() {   # name, mode, W, H, bits, parameters
	verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --top-module tb_panel_scaler --Mdir vl_$1 \
		-GBITS=$5 $6 $SRC > $1.vl 2>&1 || { cat $1.vl; exit 1; }
	vl_$1/Vtb_panel_scaler +mode=$2 +pic=p$3.hex +out=$1.txt > $1.log
	grep -v finish $1.log
	grep -q "tb_panel_scaler: 0 errors" $1.log
	$R check $3 $4 $5 p$3.hex $1.txt
}
run menu800 1 800 600 8 "-GBANK_AW=13"
run menu640 0 640 480 8 "-GBANK_AW=13"
run boardtest 2 800 600 6 "-GBANK_AW=11 -GHTOT8=2016 -GDELAY8=5920 -GRING6=0"
run tsconf 3 720 576 6 "-GBANK_AW=11 -GRING6=0 -GRING8=0 -GRING7=2"
run all720 3 720 576 8 "-GBANK_AW=13 -GRING7=2"     # with the other two modes in the module
run all800 1 800 600 8 "-GBANK_AW=13 -GRING7=2"

U=${XILINX_UNISIMS:-/opt/Xilinx/14.7/ISE_DS/ISE/verilog/src}
if [ -f "$U/unisims/OSERDES2.v" ]; then
	iverilog -g2005 -o tb_lvds_tx.vvp -s tb_lvds_tx -s glbl "$M/sim/video/tb_lvds_tx.v" "$M/rtl/video/lvds/kg_lvds_tx.v" \
		"$U/unisims/OSERDES2.v" "$U/unisims/BUFPLL.v" "$U/unisims/OBUFTDS.v" "$U/glbl.v" 2> tb_lvds_tx.iv || { cat tb_lvds_tx.iv; exit 1; }
	vvp -n tb_lvds_tx.vvp > tb_lvds_tx.log
	grep -E "ERROR|tb_lvds_tx:" tb_lvds_tx.log | head -20
	grep -q "tb_lvds_tx: 0 errors" tb_lvds_tx.log
	L="$M/rtl/video/lvds"
	iverilog -g2005 -o tb_lvds_panel.vvp -s tb_lvds_panel -s glbl -y "$U/unisims" "$M/sim/video/tb_lvds_panel.v" "$L/kg_lvds_panel.v" \
		"$L/kg_lvds_tx.v" "$L/kg_panel_scaler.v" "$M/rtl/clk/kg_pll.v" "$M/rtl/mem/kg_sdpram.v" "$M/rtl/ctl/kg_sync.v" "$U/glbl.v" \
		2> tb_lvds_panel.iv || { cat tb_lvds_panel.iv; exit 1; }
	vvp -n tb_lvds_panel.vvp > tb_lvds_panel.log
	grep -E "ERROR|tb_lvds_panel:" tb_lvds_panel.log | head -20
	grep -q "tb_lvds_panel: 0 errors" tb_lvds_panel.log
else
	echo "no ISE: tb_lvds_tx and tb_lvds_panel not run"
fi
