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
            $sdf_annotate("../02_SYN/Netlist/QHY_syn.sdf", u_dut, , ,"maximum");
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
    logic [1:0] in_col;
    logic [6:0] in_k;
    logic [35:0] in_qh_re, in_qh_im; // one column of Q^H, 4 x S0.8, row i at [9*i +: 9]
    logic [35:0] in_y_re, in_y_im; // 4 x S3.5, RX antenna i at [9*i +: 9]
    logic out_valid;
    logic [6:0] out_k;
    logic [39:0] out_y_re, out_y_im; // 4 x S3.6, layer i at [10*i +: 10]

    PATTERN u_pattern (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_col(in_col),
        .in_k(in_k),
        .in_qh_re(in_qh_re),
        .in_qh_im(in_qh_im),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_y_re(out_y_re),
        .out_y_im(out_y_im)
    );

    QHY u_dut (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_col(in_col),
        .in_k(in_k),
        .in_qh_re(in_qh_re),
        .in_qh_im(in_qh_im),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_y_re(out_y_re),
        .out_y_im(out_y_im)
    );

endmodule
