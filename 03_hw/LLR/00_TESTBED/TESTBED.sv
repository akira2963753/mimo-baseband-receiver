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
            $sdf_annotate("../02_SYN/Netlist/LLR_syn.sdf", u_dut, , ,"maximum");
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
    logic [6:0] in_k;
    logic [15:0] in_x; // layer i in [4*i +: 4]
    logic [6:0] in_ped; // U1.6
    logic [111:0] in_other; // U1.6, layer i, bit b (0: MSB) in [7*(4*i + b) +: 7]
    logic [4:0] in_inv_n0; // U5.0
    logic out_valid;
    logic [6:0] out_k;
    logic [79:0] out_llr; // S3.1, layer i, bit b in [5*(4*i + b) +: 5]

    PATTERN u_pattern (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_x(in_x),
        .in_ped(in_ped),
        .in_other(in_other),
        .in_inv_n0(in_inv_n0),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_llr(out_llr)
    );

    LLR u_dut (
        .clk(clk),
        .rst_n(rst_n),
        .in_valid(in_valid),
        .in_k(in_k),
        .in_x(in_x),
        .in_ped(in_ped),
        .in_other(in_other),
        .in_inv_n0(in_inv_n0),
        .out_valid(out_valid),
        .out_k(out_k),
        .out_llr(out_llr)
    );

endmodule
