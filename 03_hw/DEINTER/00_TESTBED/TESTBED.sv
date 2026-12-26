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
            $sdf_annotate("../02_SYN/Netlist/DEINTER_syn.sdf", u_dut, , ,"maximum");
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
    logic clk_fast, clk, rst_n;
    logic in_valid;
    logic [6:0] in_k;
    logic [79:0] in_llr; // S3.1, layer i, bit b in [5*(4*i + b) +: 5]
    logic out_ready;
    logic out_valid;
    logic [1:0] out_cw;
    logic [134:0] out_llr; // S3.1, LLR j in [5*j +: 5]

    PATTERN u_pattern (
        .clk_fast(clk_fast),
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_llr(in_llr),
        .out_ready(out_ready),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_llr(out_llr)
    );

    DEINTER u_dut (
        .clk_fast(clk_fast),
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_llr(in_llr),
        .out_ready(out_ready),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_llr(out_llr)
    );

endmodule
