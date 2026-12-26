/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    PATTERN.sv
* Project:      MIMO Baseband Receiver
* Module:       PATTERN
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

module PATTERN (
    output logic clk_fast,
    output logic clk,
    output logic rst_n,
    output logic in_valid,
    output logic [6:0] in_k,
    output logic [79:0] in_llr, // S3.1, layer i, bit b in [5*(4*i + b) +: 5]
    output logic out_ready,

    input out_valid,
    input [1:0] out_cw,
    input [134:0] out_llr // S3.1, LLR j in [5*j +: 5]
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_FAST_PERIOD = 0.624;  // 1.6 GHz
    localparam CLK_PERIOD = 2.496;  // 400 MHz
    localparam TIMEOUT = 10000000;
    localparam DECODER_CYCLES = 525; // of LDPC_DEC for one codeword, SPEC 6.4
    int fd;

    bit [15:0] GAP [$]; // clk_fast cycles since the vector before
    bit [79:0] LLR [$];
    int sent_cnt; // vectors

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_FAST_PERIOD / 2.0) clk_fast = ~clk_fast;

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_k = '0;
        in_llr = '0;
        out_ready = 1'b0;

        rst_n = 1'b1;
        force clk_fast = 1'b0;
        force clk = 1'b0;
        #20 rst_n = 1'b0;
        #20 rst_n = 1'b1;
        release clk_fast;
        release clk;
        @(negedge clk_fast);
    endtask

    //=============================================================
    //                     Input Loading Task
    //=============================================================

    task load_input_file();
        bit [95:0] word;

        fd = $fopen("../00_TESTBED/src/llr.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("            [ERROR] Cannot open input file llr.hex           ");
            $display("=============================================================");
            $fatal();
        end

        while($fscanf(fd, "%h", word) == 1) begin
            GAP.push_back(word[95:80]);
            LLR.push_back(word[79:0]);
        end

        $fclose(fd);

        $display("=============================================================");
        $display("    [INFO] Input file loading success [Total %0d vectors]    ", LLR.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_k = 'x;
        in_llr = 'x;
    endtask

    // The gaps are those of MIMO_DET, up to 4 vectors come in 4 cycles
    task automatic driver();
        for(int n = 0; n < LLR.size(); n++) begin
            if(GAP[n] > 1) begin
                drive_idle();
                repeat(GAP[n] - 1) @(negedge clk_fast);
            end
            in_valid = 1'b1;
            in_k = n % 122;
            in_llr = LLR[n];
            sent_cnt = n + 1;
            @(negedge clk_fast);
        end
        drive_idle();
    endtask

    // Plays the LDPC decoder: it takes 24 columns, then it is busy. Every second codeword it also stops between two columns.
    task automatic drive_ready();
        int cycles;

        for(int c = 0; c < LLR.size() / 122 * 3; c++) begin
            cycles = 0;
            for(int m = 0; m < 24; ) begin
                out_ready = (c % 2 == 0) || ($urandom_range(0, 3) != 0);
                @(posedge clk);
                if(out_ready && out_valid === 1'b1) m++;
                if(m > 0) cycles++;
                @(negedge clk);
            end
            out_ready = 1'b0;
            while(cycles < DECODER_CYCLES) begin
                @(negedge clk);
                cycles++;
            end
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    task automatic check();
        int codeword_num, position;
        logic [4:0] gold;

        codeword_num = LLR.size() / 122 * 3;

        for(int c = 0; c < codeword_num; c++) begin
            for(int m = 0; m < 24; m++) begin
                // out_* and out_ready change at other times than this edge
                do @(posedge clk); while(!(out_valid === 1'b1 && out_ready));

                if(out_cw !== c % 3) begin
                    $display("=============================================================");
                    $display("    [ERROR] codeword %0d, column %0d: Exp out_cw %0d, Got %0d", c, m, c % 3, out_cw);
                    $display("=============================================================");
                    $fatal();
                end

                if(sent_cnt < (c / 3 + 1) * 122) begin
                    $display("=============================================================");
                    $display("    [ERROR] codeword %0d comes before its symbol is complete ", c);
                    $display("=============================================================");
                    $fatal();
                end

                for(int j = 0; j < 27; j++) begin
                    position = (1201 * (648 * (c % 3) + 27 * m + j)) % 1944;
                    gold = LLR[c / 3 * 122 + position / 16][5*(position % 16) +: 5];
                    if(out_llr[5*j +: 5] !== gold) begin
                        $display("=============================================================");
                        $display("    [ERROR] codeword %0d, column %0d, LLR %0d: Exp %b, Got %b", c, m, j, gold, out_llr[5*j +: 5]);
                        $display("=============================================================");
                        $fatal();
                    end
                end
            end
        end

        // Nothing may come after the last codeword
        repeat(1000) begin
            @(posedge clk);
            if(out_valid !== 1'b0) begin
                $display("=============================================================");
                $display("    [ERROR] There is an output after the last codeword       ");
                $display("=============================================================");
                $fatal();
            end
        end

        $display("=============================================================");
        $display("              [SUCCESS] All %0d CODEWORDS PASS               ", codeword_num);
        $display("=============================================================");
    endtask

    //=============================================================
    //                       Timing Watchdog
    //=============================================================

    initial begin
        #(TIMEOUT);
        $display("=============================================================");
        $display("     [TIMEOUT] Simulation time exceeded watchdog limit       ");
        $display("=============================================================");
        $fatal();
    end

    //=============================================================
    //                          Main Flow
    //=============================================================

    initial begin
        drive_reset();
        load_input_file();
        fork
            driver();
            drive_ready();
            check();
        join
        #100;
        $finish;
    end

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    OUTPUT_STABLE: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid && !out_ready |=> out_valid && $stable({out_cw, out_llr})
    )
    else $fatal(1, "[ERROR]: Outputs must be stable while out_ready is low");

    // !== and === also catch an unknown out_valid
    OUTPUT_ZERO: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid !== 1'b1 |-> {out_valid, out_cw, out_llr} === '0
    )
    else $fatal(1, "[ERROR]: Outputs must be 0 while out_valid is low");

endmodule
