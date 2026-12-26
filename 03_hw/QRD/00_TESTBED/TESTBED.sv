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
            $sdf_annotate("../02_SYN/Netlist/QRD_syn.sdf", u_dut, , ,"maximum");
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
    logic clk, rst_n;
    logic in_valid;
    logic [7:0] in_k;
    logic [35:0] in_h_re, in_h_im; // one column of H, 4 x S2.6, row i at [9*i +: 9]
    logic out_valid;
    logic [7:0] out_k;
    logic [2:0] out_col;
    logic [35:0] out_re, out_im; // one column of [R | Q^H], row i at [9*i +: 9]

    PATTERN u_pattern (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_h_re(in_h_re),
        .in_h_im(in_h_im),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_col(out_col),
        .out_re(out_re),
        .out_im(out_im)
    );

    QRD u_dut (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_h_re(in_h_re),
        .in_h_im(in_h_im),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_col(out_col),
        .out_re(out_re),
        .out_im(out_im)
    );

endmodule
