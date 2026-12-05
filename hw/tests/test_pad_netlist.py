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

import os
import re
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import placed_netlist

RAW = r"""module top(clk, out);
  input clk;
  output out;
  wire \clk$SB_IO_IN ;
  wire \out$SB_IO_OUT ;
  SB_IO #(
    .PIN_TYPE(32'd1),
    .PULLUP(1'h0)
  ) \clk$sb_io  (
    .D_IN_0(\clk$SB_IO_IN ),
    .PACKAGE_PIN(clk)
  );
  SB_IO #(
    .PIN_TYPE(32'd25),
    .PULLUP(1'h0)
  ) \out$sb_io  (
    .D_OUT_0(\out$SB_IO_OUT ),
    .PACKAGE_PIN(out)
  );
  ICESTORM_LC #(
    .LUT_INIT(16'h00ff)
  ) lc (
    .O(\out$SB_IO_OUT )
  );
endmodule
"""


def flat(text):
    return re.sub(r'\s+', ' ', text)


class AbstractTest(unittest.TestCase):
    def test_direct_pins_and_open_cell_inputs(self):
        text, pads, bound = placed_netlist.abstract(RAW)
        joined = flat(text)
        self.assertEqual(pads, 2)
        self.assertEqual(bound, 1)
        self.assertNotIn('SB_IO #(', joined)
        self.assertIn(r'assign \clk$SB_IO_IN = clk', joined)
        self.assertIn(r'assign out = \out$SB_IO_OUT', joined)
        self.assertIn(".CEN(1'b1)", joined)
        self.assertIn(".I0(1'b0)", joined)

    def test_registered_input_is_rejected(self):
        with self.assertRaises(placed_netlist.NetlistError):
            placed_netlist.abstract(RAW.replace("PIN_TYPE(32'd1)", "PIN_TYPE(32'd0)"))

    def test_latched_input_is_rejected(self):
        with self.assertRaises(placed_netlist.NetlistError):
            placed_netlist.abstract(RAW.replace("PIN_TYPE(32'd1)", "PIN_TYPE(32'd3)"))

    def test_tristate_output_is_rejected(self):
        with self.assertRaises(placed_netlist.NetlistError):
            placed_netlist.abstract(RAW.replace("PIN_TYPE(32'd25)", "PIN_TYPE(32'd41)"))

    def test_bidirectional_pad_is_rejected(self):
        raw = RAW.replace(
            "    .D_OUT_0(\\out$SB_IO_OUT ),",
            "    .D_IN_0(\\out$SB_IO_OUT ),\n    .D_OUT_0(\\out$SB_IO_OUT ),",
        )
        with self.assertRaises(placed_netlist.NetlistError):
            placed_netlist.abstract(raw)

    def test_missing_pin_type_is_rejected(self):
        with self.assertRaises(placed_netlist.NetlistError):
            placed_netlist.abstract(RAW.replace("    .PIN_TYPE(32'd1),\n", ''))


if __name__ == '__main__':
    unittest.main()
