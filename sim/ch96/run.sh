#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
base=template/sys/psram
# The project generates build_id.v at the start of the Quartus flow.
# A clean checkout must also be able to run the host test before synthesis.
printf '`define BUILD_DATE "000000"\n' > "$work/build_id.v"
iverilog -g2012 -DMISTER_CHAMELEON96 -s tb_memory -Ptb_memory.RETRY="${RETRY:-0}" \
    -Ptb_memory.FULL="${FULL:-0}" -o "$work/memory" sim/ch96/tb_memory.sv rtl/ch96/*.sv \
    rtl/iec_drive/iec_ddram.sv "$base"/{psram,psram_cal3,psram_dps}.sv "$base/sim/aps6404l_model.sv"
vvp "$work/memory"
iverilog -g2012 -s tb_tape -o "$work/tape" sim/ch96/tb_tape.sv rtl/ch96/ch96_tape.sv
vvp "$work/tape"
# Icarus cannot elaborate the upstream DigiMax array assignment or user
# port procedural wire assignments. Omit only those unrelated handlers.
sed -e '/^\/\/DigiMax/,/^end$/c\reg [8:0] dac_l, dac_r;' \
    -e '/^\/\/------------- USER PORT/,/^end$/d' c128.sv > "$work/emu.sv"
iverilog -g2012 -i -I"$work" -DMISTER_CHAMELEON96 -s tb_host -o "$work/host" \
    sim/ch96/tb_host.sv "$work/emu.sv" rtl/ch96/ch96_tape.sv
vvp "$work/host"
iverilog -g2012 -i -DMISTER_CHAMELEON96 -s tb_vdc -o "$work/vdc" \
    sim/ch96/tb_vdc.sv rtl/vdc856x/vdc_signals.sv
vvp "$work/vdc"
iverilog -g2012 -s tb_reu -o "$work/reu" sim/ch96/tb_reu.sv rtl/reu.sv
vvp "$work/reu"
iverilog -g2012 -i -s tb_vdc_bus -o "$work/vdc_bus" \
    sim/ch96/tb_vdc_bus.sv rtl/vdc856x/vdc_top.sv
vvp "$work/vdc_bus"
if command -v ghdl >/dev/null; then
    flags=(--std=08 -fsynopsys --workdir="$work")
    # Quartus accepts all four binary bank choices. GHDL also requires a
    # choice for simulation-only values such as X and Z.
    sed '/case mmu_rombank is/,/end case;/s/end case;/when others => null; end case;/' \
        rtl/fpga64_buslogic.vhd > "$work/buslogic.vhd"
    ghdl -a "${flags[@]}" rtl/mmu8722.vhd "$work/buslogic.vhd" sim/ch96/tb_bus.vhd
    (cd "$work" && ghdl --elab-run "${flags[@]}" tb_bus --ieee-asserts=disable-at-0)
fi
