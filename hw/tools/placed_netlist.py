#!/usr/bin/env python3
# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright (C) 2026 Taeho Lee
#
# This source describes Open Hardware and is licensed under the CERN-OHL-P v2.
# You may redistribute and modify this documentation and make products using
# it under the terms of the CERN-OHL-P v2 (https://cern.ch/cern-ohl). This
# documentation is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
# INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
# PARTICULAR PURPOSE. Please see the CERN-OHL-P v2 for applicable conditions.

"""Turn a nextpnr `--write` netlist into the one the testbench simulates.

The pad layer is not logic. Each `SB_IO` becomes the wire between the pad and
the fabric side, and the `ICESTORM_LC` inputs the netlist leaves open are bound
to the value the cell substitutes for z. Only the direct input and direct
output pin types are accepted: a registered, latched, tri-state, or
bidirectional pad would make the direct-wire replacement change behaviour, so
it is rejected rather than silently simulated.
"""

import re
import sys

LC_PULL = {
    'I0': "1'b0", 'I1': "1'b0", 'I2': "1'b0", 'I3': "1'b0",
    'CIN': "1'b0", 'CLK': "1'b0", 'CEN': "1'b1", 'SR': "1'b0",
}


class NetlistError(Exception):
    """The netlist uses a construct the direct-wire transform cannot keep."""


def _direct_pin(kind, is_input):
    if is_input:
        # [5:4]=00 no output driver, bit0 direct from the pad, bit1 no latch.
        return ((kind >> 4) & 0b11) == 0 and (kind & 0b11) == 0b01
    # [5:4]=01 always driven, bits [3:2]=10 straight from D_OUT_0.
    return ((kind >> 4) & 0b11) == 0b01 and ((kind >> 2) & 0b11) == 0b10


def _net(token):
    # An escaped identifier ends at whitespace, and yosys writes the terminating
    # space itself; stripping it merges the next token.
    token = token.strip()
    return token + ' ' if token.startswith('\\') else token


def abstract(text, name='netlist'):
    """Return (verilog, pads, bound) for the placed netlist in *text*."""
    lines = text.splitlines()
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
            raise NetlistError('unterminated %s instance in %s' % (head, name))

        body = '\n'.join(block)
        if head == 'ICESTORM_LC #(':
            wired = set(re.findall(r'\.(\w+)\(', body))
            missing = [(pin, value) for pin, value in LC_PULL.items() if pin not in wired]
            if missing:
                close = len(block) - 1
                last = close - 1
                if not block[last].rstrip().endswith((',', '(')):
                    block[last] = block[last].rstrip() + ','
                for offset, (pin, value) in enumerate(missing):
                    comma = ',' if offset < len(missing) - 1 else ''
                    block.insert(close + offset, '    .%s(%s)%s' % (pin, value, comma))
                bound += 1
            kept.extend(block)
            continue

        pin = re.search(r'\.PACKAGE_PIN\(([^)]*)\)', body)
        d_in = re.search(r'\.D_IN_0\(([^)]*)\)', body)
        d_out = re.search(r'\.D_OUT_0\(([^)]*)\)', body)
        if pin is None or (d_in is None) == (d_out is None):
            raise NetlistError('unexpected SB_IO instance in %s:\n%s' % (name, body))

        pin_type = re.search(r"\.PIN_TYPE\(\s*\d+'d(\d+)\s*\)", body)
        if pin_type is None:
            raise NetlistError('SB_IO without a literal PIN_TYPE in %s:\n%s' % (name, body))
        kind = int(pin_type.group(1))
        if not _direct_pin(kind, d_in is not None):
            raise NetlistError('SB_IO PIN_TYPE %d is not a direct %s pin in %s' %
                               (kind, 'input' if d_in is not None else 'output', name))

        pad = pin.group(1).strip()
        if d_in is not None:
            links.append('  assign %s = %s;' % (_net(d_in.group(1)), pad))
        else:
            links.append('  assign %s = %s;' % (pad, _net(d_out.group(1))))

    ends = [i for i, line in enumerate(kept) if line.strip() == 'endmodule']
    if not ends:
        raise NetlistError('no endmodule in ' + name)
    kept[ends[-1]:ends[-1]] = links
    return '\n'.join(kept) + '\n', len(links), bound


def main(argv):
    if len(argv) != 3:
        print('usage: placed_netlist.py <raw.v> <out.v>', file=sys.stderr)
        return 2
    raw, out = argv[1], argv[2]
    try:
        text, pads, bound = abstract(open(raw).read(), raw)
    except NetlistError as error:
        print(error, file=sys.stderr)
        return 1
    open(out, 'w').write(text)
    print('pads abstracted: %d, cells bound: %d' % (pads, bound))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
