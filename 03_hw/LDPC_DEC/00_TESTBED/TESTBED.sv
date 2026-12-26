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
            $sdf_annotate("../02_SYN/Netlist/LDPC_DEC_syn.sdf", u_dut, , ,"maximum");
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
    logic clk, clk_slow, rst_n;
    logic in_valid, in_ready;
    logic [1:0] in_cw;
    logic [134:0] in_llr; // S3.1, LLR j in [5*j +: 5]
    logic out_valid;
    logic [1:0] out_cw;
    logic [26:0] out_bits;
    logic out_ok;

    PATTERN u_pattern (
        .clk(clk),
        .clk_slow(clk_slow),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_cw(in_cw),
        .in_llr(in_llr),
        .in_ready(in_ready),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_bits(out_bits),
        .out_ok(out_ok)
    );

    LDPC_DEC u_dut (
        .clk(clk),
        .clk_slow(clk_slow),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_cw(in_cw),
        .in_llr(in_llr),
        .in_ready(in_ready),
        .out_valid(out_valid),
        .out_cw(out_cw),
        .out_bits(out_bits),
        .out_ok(out_ok)
    );

endmodule
