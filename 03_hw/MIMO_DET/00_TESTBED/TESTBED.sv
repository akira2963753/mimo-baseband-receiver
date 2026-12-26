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
            $sdf_annotate("../02_SYN/Netlist/MIMO_DET_syn.sdf", u_dut, , ,"maximum");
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
    logic in_valid, in_ready;
    logic [6:0] in_k;
    logic [39:0] in_y_re, in_y_im; // S3.6, layer i at [10*i +: 10]
    logic [35:0] in_r_diag; // S2.6, layer i at [9*i +: 9]
    logic [53:0] in_r_re, in_r_im; // S2.6, r01, r02, r03, r12, r13, r23 at [9*i +: 9]
    logic [6:0] in_margin; // U1.6
    logic out_valid;
    logic [6:0] out_k;
    logic [15:0] out_x; // symbol of layer i at [4*i +: 4]
    logic [6:0] out_ped; // U1.6
    logic [111:0] out_other; // U1.6, bit b of layer i at [7*(4*i + b) +: 7]

    PATTERN u_pattern (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .in_r_diag(in_r_diag),
        .in_r_re(in_r_re),
        .in_r_im(in_r_im),
        .in_margin(in_margin),
        .in_ready(in_ready),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_x(out_x),
        .out_ped(out_ped),
        .out_other(out_other)
    );

    MIMO_DET u_dut (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_y_re(in_y_re),
        .in_y_im(in_y_im),
        .in_r_diag(in_r_diag),
        .in_r_re(in_r_re),
        .in_r_im(in_r_im),
        .in_margin(in_margin),
        .in_ready(in_ready),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_x(out_x),
        .out_ped(out_ped),
        .out_other(out_other)
    );

endmodule
