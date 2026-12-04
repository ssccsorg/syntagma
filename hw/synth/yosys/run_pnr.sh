#!/usr/bin/env bash
# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright (C) 2026 Taeho Lee
#
# This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
# You may redistribute and modify this documentation and make products using
# it under the terms of the CERN-OHL-P v2 (https://cern.ch/cern-ohl). This
# documentation is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
# INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
# PARTICULAR PURPOSE. Please see the CERN-OHL-P v2 for applicable conditions.
#
# Place and route the demo for one board, then produce that board's bitstream
# and timing report. The boards do not share a toolchain, so each case below is
# a complete flow and neither branch reads the other board's constraints.
#
#   board          design        synthesis      place and route    packing
#   lp384          tagma_demo    synth_ice40    nextpnr-ice40      icepack
#   upduino31      tagma_demo    synth_ice40    nextpnr-ice40      icepack
#   icesugar_pro   bringup       synth_ecp5     nextpnr-ecp5       ecppack
#   icesugar_pro   tagma_demo    synth_ecp5     nextpnr-ecp5       ecppack
#   icesugar_pro   stream        synth_ecp5     nextpnr-ecp5       ecppack
#   icesugar_pro   verify        synth_ecp5     nextpnr-ecp5       ecppack
#   icesugar_pro   stream_check  synth_ecp5     nextpnr-ecp5       ecppack
#
# nextpnr-ecp5 is not packaged by Homebrew. Put OSS CAD Suite on PATH before
# running the icesugar_pro case.
#
# Environment note: icetime needs the iCE40 chipdb files discoverable.
# On macOS Homebrew, the icestorm chipdb lives under
#   $(brew --prefix icestorm)/share/icestorm/chipdb
# while icetime looks under share/icebox; a symlink may be required:
#   ln -s $(brew --prefix icestorm)/share/icestorm/chipdb \
#         $(brew --prefix)/share/icebox
#
# Usage:
#   ./run_pnr.sh [lp384|upduino31|icesugar_pro] [bringup|tagma_demo|stream|stream_check|verify|volume|anchor]

set -euo pipefail
cd "$(dirname "$0")"

BOARD="${1:-lp384}"
DESIGN="${2:-bringup}"
NAME=""
REPORT="${DESIGN}"
BOARDS="../../boards"
NETLIST_ONLY="${NETLIST_ONLY:-0}"

mkdir -p reports out

case "$BOARD" in
lp384)
    D=out/lp384
    R=reports/lp384
    mkdir -p "$D" "$R"

    NEXTPNR_HELP="$(nextpnr-ice40 --help 2>&1 || true)"
    case "$NEXTPNR_HELP" in
    *--write*) ;;
    *) echo "nextpnr-ice40 has no --write: the LP384 placed-netlist channel needs 0.6 or newer" >&2; exit 1 ;;
    esac

    echo "--- yosys: demo top synthesis (iCE40) ---"
    yosys -q -s synth_demo.ys

    echo "--- nextpnr-ice40: place and route (LP384 CM49) ---"
    nextpnr-ice40 --lp384 --package cm49 \
        --json out/tagma_demo_top.json \
        --pcf "$BOARDS/lp384/tagma_demo.pcf" \
        --asc "$D/tagma_demo_top.asc" \
        --write "$D/tagma_demo_top_placed.json" \
        --freq 12 --timing-allow-fail 2>&1 | tee "$R/pnr.log" | tail -20

    echo "--- yosys: the placed-and-routed netlist for simulation ---"
    yosys -q -p "read_json $D/tagma_demo_top_placed.json; rename top tagma_demo_top_postpnr; write_verilog -noattr $D/tagma_demo_top_placed_raw.v"

    # SB_IO is an inout cell, so a pad wired to a top-level input reads as a
    # driver on that input and Verilator refuses the netlist. The pad layer is
    # not logic: each cell is replaced by the wire between the pad and the
    # fabric side, which is what the IO tile does for a PIN_TYPE it holds
    # constant.
    #
    # ICESTORM_LC reads its inputs with `=== 1'bz`, and Verilator rejects a z
    # that reaches a port, which is what an open input becomes. Each open input
    # is bound to the value the cell substitutes for z itself.
    python3 - "$D" <<'PY'
import re
import sys

d = sys.argv[1]
raw = d + '/tagma_demo_top_placed_raw.v'
out = d + '/tagma_demo_top_placed.v'
lines = open(raw).read().splitlines()

LC_PULL = {
    'I0': "1'b0", 'I1': "1'b0", 'I2': "1'b0", 'I3': "1'b0",
    'CIN': "1'b0", 'CLK': "1'b0", 'CEN': "1'b1", 'SR': "1'b0",
}

kept = []
links = []
bound = 0
index = 0
while index < len(lines):
    head = lines[index].strip()
    if head not in ('SB_IO #(', 'ICESTORM_LC #('):
        kept.append(lines[index])
        index += 1
        continue

    block = []
    while index < len(lines):
        block.append(lines[index])
        index += 1
        if block[-1].strip() == ');':
            break
    else:
        sys.exit('unterminated %s instance in %s' % (head, raw))

    body = '\n'.join(block)
    if head == 'ICESTORM_LC #(':
        wired = set(re.findall(r'\.(\w+)\(', body))
        missing = [(name, value) for name, value in LC_PULL.items() if name not in wired]
        if missing:
            close = len(block) - 1
            last = close - 1
            if not block[last].rstrip().endswith((',', '(')):
                block[last] = block[last].rstrip() + ','
            for offset, (name, value) in enumerate(missing):
                comma = ',' if offset < len(missing) - 1 else ''
                block.insert(close + offset, '    .%s(%s)%s' % (name, value, comma))
            bound += 1
        kept.extend(block)
        continue

    pin = re.search(r'\.PACKAGE_PIN\(([^)]*)\)', body)
    d_in = re.search(r'\.D_IN_0\(([^)]*)\)', body)
    d_out = re.search(r'\.D_OUT_0\(([^)]*)\)', body)
    if pin is None or (d_in is None) == (d_out is None):
        sys.exit('unexpected SB_IO instance in ' + raw + ':\n' + body)

    pin_type = re.search(r"\.PIN_TYPE\(\s*\d+'d(\d+)\s*\)", body)
    if pin_type is None:
        sys.exit('SB_IO without a literal PIN_TYPE in ' + raw + ':\n' + body)
    kind = int(pin_type.group(1))
    if d_in is not None:
        # Direct input: no output driver, straight from the pad, no latch.
        direct = ((kind >> 4) & 0b11) == 0 and (kind & 0b11) == 0b01
    else:
        # Always-driven output, taken straight from D_OUT_0.
        direct = ((kind >> 4) & 0b11) == 0b01 and ((kind >> 2) & 0b11) == 0b10
    if not direct:
        sys.exit('SB_IO PIN_TYPE %d is not a direct %s pin in %s' %
                 (kind, 'input' if d_in is not None else 'output', raw))

    pad = pin.group(1).strip()

    def net(group):
        # An escaped identifier ends at whitespace, and yosys writes the
        # terminating space itself; stripping it merges the next token.
        name = group.group(1).strip()
        return name + ' ' if name.startswith('\\') else name

    if d_in is not None:
        links.append('  assign %s = %s;' % (net(d_in), pad))
    else:
        links.append('  assign %s = %s;' % (pad, net(d_out)))

end = max(i for i, line in enumerate(kept) if line.strip() == 'endmodule')
kept[end:end] = links
open(out, 'w').write('\n'.join(kept) + '\n')
print('pads abstracted: %d, cells bound: %d' % (len(links), bound))
PY

    # The cell model reads its inputs with ===, which Verilator refuses on a
    # module port. Only the cells the netlist instantiates are kept: the model
    # also carries RAM primitives whose syntax older Verilator rejects, and the
    # netlist does not use them. The netlist drives every kept input, so the z
    # fallbacks are dead.
    python3 - "$D" <<'PY'
import os
import re
import shutil
import subprocess
import sys

d = sys.argv[1]

# Ubuntu's yosys package ships the data directory without yosys-config, so the
# lookup falls back to the layout both Homebrew and Debian install.
def datadir():
    try:
        return subprocess.check_output(['yosys-config', '--datdir'], text=True).strip()
    except (OSError, subprocess.CalledProcessError):
        pass
    yosys = shutil.which('yosys')
    if yosys is None:
        sys.exit('cannot locate yosys')
    return os.path.normpath(os.path.join(os.path.dirname(os.path.realpath(yosys)), '..', 'share', 'yosys'))

model = os.path.join(datadir(), 'ice40', 'cells_sim.v')
if not os.path.exists(model):
    sys.exit('no ice40 cell model at ' + model)
text = open(model).read()

blocks = {}
for match in re.finditer(r'^module\s+(\w+)\b', text, re.M):
    end = re.search(r'^endmodule\b', text[match.start():], re.M)
    if end is None:
        sys.exit('unterminated module ' + match.group(1) + ' in ' + model)
    blocks[match.group(1)] = text[match.start():match.start() + end.end()]

instance = re.compile(r'^\s*([A-Za-z_]\w*)\s*(?:#\s*\(|\w+\s*\()', re.M)
keywords = {'module', 'input', 'output', 'inout', 'wire', 'reg', 'assign', 'endmodule'}

def instantiates(source):
    return {name for name in instance.findall(source) if name not in keywords}

wanted = set()
queue = instantiates(open(d + '/tagma_demo_top_placed.v').read())
while queue:
    name = queue.pop()
    if name in wanted or name not in blocks:
        continue
    wanted.add(name)
    queue |= instantiates(blocks[name])

if not wanted:
    sys.exit('no cell module matched the netlist in ' + d)

body = '\n\n'.join(blocks[name] for name in sorted(wanted))
body, count = re.subn(r"\((\w+) === 1'bz\) \? 1'b[01] : \1", r'\1', body)
header = '// Derived from ' + model + ': the cells this netlist instantiates.\n'
open(d + '/cells_sim_2state.v', 'w').write(header + body + '\n')
print('cell model: %s, %d z fallbacks replaced' % (' '.join(sorted(wanted)), count))
PY

    # The channel itself needs only the netlist and the cell model; the timing
    # report, the bitstream, and the recovery record are the boundary artifacts
    # and are produced by the default run of `make pnr`.
    if [ "$NETLIST_ONLY" = 1 ]; then
        # A netlist-only run did not build the bitstream or the recovery, so a
        # file left by an earlier full run would look current beside it.
        rm -f "$D/tagma_demo_top.bin" "$D/tagma_demo_top_postpnr.v" "$D/tagma_demo_top_postpnr.raw.v"
        echo "netlist:   $D/tagma_demo_top_placed.v"
        echo "cells:     $D/cells_sim_2state.v"
        exit 0
    fi

    echo "--- icetime: timing report ---"
    icetime -d lp384 -t "$D/tagma_demo_top.asc" 2>&1 | tee "$R/icetime.txt"

    echo "--- icepack: bitstream ---"
    icepack "$D/tagma_demo_top.asc" "$D/tagma_demo_top.bin"

    echo "--- icebox_vlog: recover the placed-and-routed logic (record only) ---"
    # The recovery is known not to simulate on this part, and the placed-netlist
    # channel above does not read it. A failure here is reported and skipped.
    rm -f "$D/tagma_demo_top_postpnr.v" "$D/tagma_demo_top_postpnr.raw.v"
    if ! (
        set -e
        icebox_vlog -c -p "$BOARDS/lp384/tagma_demo.pcf" -n tagma_demo_top_postpnr \
            "$D/tagma_demo_top.asc" > "$D/tagma_demo_top_postpnr.raw.v"

        # The die exposes IO tiles the CM49 package does not bond out; icebox_vlog
        # lists them as io_* ports and also drives them as regs, which is not valid
        # Verilog. Drop the unbonded names from the port list and keep the regs.
        python3 - "$D" <<'PY'
import re
import sys

d = sys.argv[1]
raw = d + '/tagma_demo_top_postpnr.raw.v'
out = d + '/tagma_demo_top_postpnr.v'
lines = open(raw).read().splitlines()
for index, line in enumerate(lines):
    if line.startswith('module tagma_demo_top_postpnr'):
        line = re.sub(r'\b(?:input|output|inout)\s+io_\d+_\d+_\d+\s*,\s*', '', line)
        line = re.sub(r',\s*(?:input|output|inout)\s+io_\d+_\d+_\d+\b', '', line)
        lines[index] = line
        break

text = '\n'.join(lines)
names = set(re.findall(r'\bio_\d+_\d+_\d+\b', text))
declared = set(re.findall(r'\breg\s+(io_\d+_\d+_\d+)\b', text))
for name in sorted(names - declared):
    lines.insert(index + 1, f'reg {name} = 0;')

open(out, 'w').write('\n'.join(lines) + '\n')
PY
    ); then
        echo "icebox_vlog recovery failed; the placed netlist does not use it" >&2
    fi

    echo "bitstream: $D/tagma_demo_top.bin"
    echo "timing:    $R/icetime.txt"
    echo "recovered: $D/tagma_demo_top_postpnr.v"
    echo "placed:    $D/tagma_demo_top_placed.v"
    ;;

upduino31)
    D=out/upduino31
    R=reports/upduino31
    mkdir -p "$D" "$R"

    echo "--- yosys: demo top synthesis (iCE40) ---"
    yosys -q -s synth_demo.ys

    echo "--- nextpnr-ice40: place and route ---"
    nextpnr-ice40 --up5k --package sg48 \
        --json out/tagma_demo_top.json \
        --pcf "$BOARDS/upduino31/tagma_demo.pcf" \
        --asc "$D/tagma_demo_top.asc" \
        --freq 12 2>&1 | tee "$R/pnr.log" | tail -20

    echo "--- icetime: timing report ---"
    icetime -d up5k -t "$D/tagma_demo_top.asc" 2>&1 | tee "$R/icetime.txt"

    echo "--- icepack: bitstream ---"
    icepack "$D/tagma_demo_top.asc" "$D/tagma_demo_top.bin"

    echo "--- icebox_vlog: recover the placed-and-routed logic for simulation ---"
    icebox_vlog -c -p "$BOARDS/upduino31/tagma_demo.pcf" -n tagma_demo_top_postpnr \
        "$D/tagma_demo_top.asc" > "$D/tagma_demo_top_postpnr.v"

    echo "bitstream: $D/tagma_demo_top.bin"
    echo "timing:    $R/icetime.txt"
    echo "recovered: $D/tagma_demo_top_postpnr.v"
    ;;

icesugar_pro)
    D=out/icesugar_pro
    R=reports/icesugar_pro
    mkdir -p "$D" "$R"

    case "$DESIGN" in
    bringup)
        SRC="$BOARDS/icesugar_pro/bringup.v"
        TOP=bringup
        LPF="$BOARDS/icesugar_pro/bringup.lpf"
        PARAMS=""
        ;;
    tagma_demo)
        SRC="../../rtl/tagma_decoder.v ../../rtl/demo/tagma_demo_top.v"
        TOP=tagma_demo_top
        LPF="$BOARDS/icesugar_pro/tagma_demo.lpf"
        # The RGB LED lights on a high level, unlike the Upduino's.
        PARAMS="chparam -set LED_ACTIVE_LOW 0 tagma_demo_top"
        ;;
    stream)
        SRC="../../rtl/tagma_decoder_pipe.v ../../rtl/demo/tagma_pipe_top.v"
        TOP=tagma_pipe_top
        LPF="$BOARDS/icesugar_pro/stream.lpf"
        # The code source is a counter, so the reported path is a register to
        # register path through the decoder rather than a cross-domain one.
        PARAMS=""
        ;;
    stream_check)
        SRC="../../rtl/tagma_decoder.v ../../rtl/tagma_decoder_pipe.v ../../rtl/demo/tagma_pipe_pll.v ../../rtl/demo/tagma_pipe_check_top.v"
        TOP=tagma_pipe_check_top
        LPF="$BOARDS/icesugar_pro/stream_check.lpf"
        # Runs from the PLL output so the check covers the pipeline above the
        # board clock, and reports the three observations on the RGB balls.
        PARAMS=""
        ;;
    verify)
        # The output rate is a build parameter, because the point of this image
        # is to find where the decode stops matching as the clock goes up.
        MHZ="${VERIFY_MHZ:-40}"
        PLL="out/pipe_pll_${MHZ}.v"
        echo "--- ecppll: 25 MHz to $MHZ MHz ---"
        ecppll -i 25 -o "$MHZ" -f "$PLL" --module pipe_pll \
            --clkin_name clk_in --clkout0_name clk >/dev/null
        SRC="../../rtl/tagma_decoder_pipe.v $PLL ../../rtl/demo/tagma_pipe_verify_top.v"
        TOP=tagma_pipe_verify_top
        LPF="$BOARDS/icesugar_pro/verify.lpf"
        # The expected checksum is derived from the anchors tagma_core writes,
        # so the die is checked against the reference rather than against itself.
        CHECKSUM=$(python3 ../../tools/tagma_checksum.py ../../rtl/golden_anchors.hex)
        PARAMS="chparam -set EXPECTED 32'h$CHECKSUM $TOP"
        NAME="${TOP}_${MHZ}mhz"
        REPORT="verify_${MHZ}mhz"
        ;;
    volume)
        # The same rate parameter as `verify`, because the point is the same:
        # the volume's addresses are checked at the rate the die can hold.
        MHZ="${VERIFY_MHZ:-40}"
        PLL="out/pipe_pll_${MHZ}.v"
        ROM="out/volume_rom.hex"
        if [ ! -s "$ROM" ]; then
            echo "missing $ROM: the volume's coordinate values are the input" >&2
            echo "run the host check that writes it, then build again" >&2
            exit 1
        fi
        COUNT=$(wc -l < "$ROM" | tr -d ' ')
        if [ "$COUNT" -eq 0 ]; then
            echo "$ROM is empty, so there is nothing to check" >&2
            exit 1
        fi
        echo "--- ecppll: 25 MHz to $MHZ MHz ---"
        ecppll -i 25 -o "$MHZ" -f "$PLL" --module pipe_pll \
            --clkin_name clk_in --clkout0_name clk >/dev/null
        SRC="../../rtl/tagma_decoder_pipe.v $PLL ../../rtl/demo/tagma_volume_verify_top.v"
        TOP=tagma_volume_verify_top
        LPF="$BOARDS/icesugar_pro/volume.lpf"
        # The host computes this over the same values, so the die is checked
        # against a second implementation rather than against itself.
        CHECKSUM="${EXPECTED_CHECKSUM:?set EXPECTED_CHECKSUM to the value the host computed}"
        PARAMS="chparam -set EXPECTED 32'h$CHECKSUM -set COUNT $COUNT $TOP"
        NAME="${TOP}_${MHZ}mhz"
        REPORT="volume_${MHZ}mhz"
        ;;
    anchor)
        # The ROM is an anchor file itself, so the die compares each line's pack
        # against the decoder's answer for that line's offset. A sum cannot say
        # which coordinate was wrong, and two packs that trade value keep the
        # total, so this is the check a checksum image cannot make.
        MHZ="${VERIFY_MHZ:-40}"
        PLL="out/pipe_pll_${MHZ}.v"
        SRC_ROM="${ANCHOR_ROM:-../../rtl/golden_anchors.hex}"
        if [ ! -s "$SRC_ROM" ]; then
            echo "missing $SRC_ROM: the anchor lines are the input" >&2
            echo "run tools/anchor_fixtures.py to write one, then build again" >&2
            exit 1
        fi
        # The top reads a fixed path, because $readmemh resolves against the
        # synthesis working directory. Copying is what lets one design build
        # from more than one anchor file.
        cp "$SRC_ROM" out/anchor_rom.hex
        # Lines of data, not newlines: a file whose last line has no newline would otherwise be one
        # short of what $readmemh loads, and the sweep would skip that line without saying so. Only
        # hex words count, which is what readmemh reads past a blank line or a comment.
        COUNT=$(grep -cE '^[0-9A-Fa-f]+$' out/anchor_rom.hex || true)
        if [ "$COUNT" -eq 0 ]; then
            echo "$SRC_ROM holds no anchor line, so there is nothing to compare" >&2
            exit 1
        fi
        echo "--- ecppll: 25 MHz to $MHZ MHz ---"
        ecppll -i 25 -o "$MHZ" -f "$PLL" --module pipe_pll \
            --clkin_name clk_in --clkout0_name clk >/dev/null
        SRC="../../rtl/tagma_decoder_pipe.v $PLL ../../rtl/tagma_anchor_verify_top.v"
        TOP=tagma_anchor_verify_top
        LPF="$BOARDS/icesugar_pro/anchor.lpf"
        # COUNT comes from the file being synthesised, so the die cannot be told
        # a length its ROM does not have.
        PARAMS="chparam -set COUNT $COUNT $TOP"
        NAME="${TOP}_${MHZ}mhz_${ANCHOR_TAG:-alphabet}"
        REPORT="anchor_${MHZ}mhz"
        ;;
    led)
        SRC="../../rtl/demo/led_check_top.v"
        TOP=led_check_top
        LPF="$BOARDS/icesugar_pro/led.lpf"
        PARAMS=""
        ;;
    stage)
        SRC="../../rtl/demo/stage_check_top.v"
        TOP=stage_check_top
        LPF="$BOARDS/icesugar_pro/stage.lpf"
        # MIRROR selects which stage bit reaches pin_match, so a host can test
        # one input at a time without a person watching the LED.
        PARAMS="chparam -set MIRROR ${MIRROR:-0} $TOP"
        NAME="stage_check_top_m${MIRROR:-0}"
        REPORT="stage_m${MIRROR:-0}"
        ;;
    *)
        echo "unknown design for $BOARD: $DESIGN (expected bringup, tagma_demo, stream, stream_check, verify, volume, anchor, led or stage)" >&2
        exit 1
        ;;
    esac

    if [ -z "$NAME" ]; then
        NAME="$TOP"
    fi

    # No ECP5 equivalent of icebox_vlog exists, so this flow ends at the
    # bitstream and the nextpnr timing summary.
    echo "--- yosys: $DESIGN synthesis (ECP5) ---"
    YOSYS_SCRIPT="read_verilog -sv $SRC"
    if [ -n "$PARAMS" ]; then
        YOSYS_SCRIPT="$YOSYS_SCRIPT; $PARAMS"
    fi
    YOSYS_SCRIPT="$YOSYS_SCRIPT; synth_ecp5 -top $TOP -json $D/$NAME.json"
    yosys -q -p "$YOSYS_SCRIPT"

    echo "--- nextpnr-ecp5: place and route ---"
    nextpnr-ecp5 --25k --package CABGA256 --speed 6 \
        --json "$D/$NAME.json" \
        --lpf "$LPF" \
        --textcfg "$D/$NAME.config" \
        --freq 25 2>&1 | tee "$R/pnr_${REPORT}.log" | tail -20

    echo "--- ecppack: bitstream ---"
    ecppack "$D/$NAME.config" "$D/$NAME.bit"

    echo "bitstream: $D/$NAME.bit"
    echo "config:    $D/$NAME.config"
    echo "timing:    $R/pnr_${REPORT}.log"
    ;;

*)
    echo "unknown board: $BOARD (expected upduino31 or icesugar_pro)" >&2
    exit 1
    ;;
esac
