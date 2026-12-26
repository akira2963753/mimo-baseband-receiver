/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    TESTBED.sv
* Project:      MIMO Baseband Receiver
* Module:       TESTBED
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

module TESTBED();

    //=============================================================
    //                   Sim Mode & SDF Annotate
    //=============================================================
    `ifdef GATE
        initial begin
            $display("=============================================================");
            $display("             [INFO] GATE-LEVEL SIMULATION START");
            $display("=============================================================");
            $sdf_annotate("../02_SYN/Netlist/MIMO_RX_syn.sdf", u_dut, , ,"maximum");
        end
    `else
        initial begin
            $display("=============================================================");
            $display("             [INFO] BEHAVIORAL SIMULATION START");
            $display("=============================================================");
        end
    `endif

    //=============================================================
    //                          FSDB Dump
    //=============================================================
    initial begin
        $fsdbDumpfile("TESTBED.fsdb");
        $fsdbDumpvars(0, TESTBED, "+mda");
    end

    //=============================================================
    //                      Design & Pattern
    //=============================================================
    logic clk, clk_2x, clk_4x, rst_n;
    logic in_start;
    logic in_valid;
    logic [7:0] in_k;
    logic [35:0] in_y_re;
    logic [35:0] in_y_im;
    logic [6:0] in_margin;
    logic [4:0] in_inv_n0;
    logic [1:0] out_valid;
    logic [3:0] out_cw;
    logic [53:0] out_bits;
    logic [1:0] out_ok;

    PATTERN u_pattern (
        .clk(clk),
        .clk_2x(clk_2x),
        .clk_4x(clk_4x),
        .rst_n(rst_n),
        .in_start(in_start),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .in_margin(in_margin),
        .in_inv_n0(in_inv_n0),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_bits(out_bits),
        .out_ok(out_ok)
    );

    MIMO_RX u_dut (
        .clk(clk),
        .clk_2x(clk_2x),
        .clk_4x(clk_4x),
        .rst_n(rst_n),
        .in_start(in_start),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .in_margin(in_margin),
        .in_inv_n0(in_inv_n0),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_bits(out_bits),
        .out_ok(out_ok)
    );

endmodule
