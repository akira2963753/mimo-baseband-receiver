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
    output logic clk,
    output logic clk_2x,
    output logic clk_4x,
    output logic rst_n,
    output logic in_start,
    output logic in_valid,
    output logic [7:0] in_k,
    output logic [35:0] in_y_re, // S3.5, RX antenna i in [9*i +: 9]
    output logic [35:0] in_y_im,
    output logic [6:0] in_margin, // U1.6
    output logic [4:0] in_inv_n0, // U5.0

    input [1:0] out_valid,
    input [3:0] out_cw, // lane n in [2*n +: 2]
    input [53:0] out_bits, // lane n in [27*n +: 27]
    input [1:0] out_ok
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_4X_PERIOD = 0.624; // 1.6 GHz, the others are 2 and 4 times as long
    localparam TIMEOUT = 1000000;
    localparam real SNR = 16.5; // dB, of the input file
    localparam SYMBOL_CYCLES = 1600; // of clk, 4 us
    localparam IN_INTERVAL = 5;
    localparam LATENCY_MAX = 4800; // of clk, 12 us from the last y of a symbol to its last information bits
    localparam real FER_MAX = 0.01;
    int fd;

    bit [71:0] Y [$];
    bit [323:0] INFO [$];

    bit [2:0] phase;
    int cycle; // of clk
    int symbol_end [$]; // cycle of the last y of each data symbol
    int wrong_cnt, undetected_cnt, latency_max;

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    // The three clocks come from one source, their rising edges have to be aligned
    always #(CLK_4X_PERIOD / 2.0) begin
        phase = phase + 3'd1;
        clk_4x = ~phase[0];
        clk_2x = ~phase[1];
        clk = ~phase[2];
    end

    always @(posedge clk) cycle++;

    task automatic drive_reset();
        in_start = 1'b0;
        in_valid = 1'b0;
        in_k = '0;
        in_y_re = '0;
        in_y_im = '0;
        in_margin = '0;
        in_inv_n0 = '0;

        rst_n = 1'b1;
        force clk = 1'b0;
        force clk_2x = 1'b0;
        force clk_4x = 1'b0;
        #20 rst_n = 1'b0;
        #20 rst_n = 1'b1;
        phase = 3'd7;
        release clk;
        release clk_2x;
        release clk_4x;
        repeat(4) @(negedge clk); // the design leaves the reset two edges of clk later
    endtask

    //=============================================================
    //                     Input Loading Task
    //=============================================================

    task load_input_file();
        bit [71:0] y_word;
        bit [323:0] info_word;

        fd = $fopen("../00_TESTBED/src/y.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("     [ERROR] Cannot open y.hex, run 01_sw/gen/gen_rx.py      ");
            $display("=============================================================");
            $fatal();
        end
        while($fscanf(fd, "%h", y_word) == 1) Y.push_back(y_word);
        $fclose(fd);

        fd = $fopen("../00_TESTBED/src/info.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("    [ERROR] Cannot open info.hex, run 01_sw/gen/gen_rx.py    ");
            $display("=============================================================");
            $fatal();
        end
        while($fscanf(fd, "%h", info_word) == 1) INFO.push_back(info_word);
        $fclose(fd);

        $display("=============================================================");
        $display("  [INFO] Input file loading success [%0d frames, %0d codewords]", Y.size() / 5120, INFO.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_start = 1'b0;
        in_valid = 1'b0;
        in_k = 'x;
        in_y_re = 'x;
        in_y_im = 'x;
        in_margin = 'x;
        in_inv_n0 = 'x;
    endtask

    // y(0) comes every 4 us. The other y of a symbol come as fast as possible, evenly, late, or with random gaps.
    task automatic driver();
        int symbol, mode, spare, gap;
        real sigma2;

        sigma2 = 4.0 / (10.0 ** (SNR / 10.0));

        for(int i = 0; i < Y.size(); i++) begin
            symbol = i / 256 % 20;
            if(i % 256 == 0) begin
                mode = $urandom_range(0, 3);
                spare = SYMBOL_CYCLES - 256 * IN_INTERVAL;
            end

            in_start = (i % 5120 == 0);
            in_valid = 1'b1;
            in_k = i % 256;
            {in_y_re, in_y_im} = Y[i];
            if(symbol == 4 && in_k == 0) begin
                in_margin = $rtoi(2.0 * sigma2 * 64.0 + 0.5);
                in_inv_n0 = $rtoi(1.0 / sigma2 + 0.5);
            end
            if(symbol >= 4 && in_k == 255) symbol_end.push_back(cycle);
            @(negedge clk);

            case(mode)
                0: gap = 0;
                1: gap = (i % 4 == 3)? 2 : 1;
                2: gap = spare;
                default: gap = ($urandom_range(0, 15) == 0)? $urandom_range(0, 40) : 0;
            endcase
            if(gap > spare || i % 256 == 255) gap = spare;
            spare = spare - gap;

            drive_idle();
            repeat(IN_INTERVAL - 1 + gap) @(negedge clk);
        end
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    // The outputs of a lane come in the order of its codewords, 12 cycles without a gap for each
    task automatic check(input int lane);
        int symbol_num, latency;
        logic [323:0] bits;
        logic ok;
        bit [323:0] gold;

        symbol_num = INFO.size() / 6;

        for(int c = 0; c < 3 * symbol_num; c++) begin
            do @(negedge clk_4x); while(out_valid[lane] === 1'b0);

            for(int m = 0; m < 12; m++) begin
                if(m > 0) @(negedge clk_4x);
                else ok = out_ok[lane];

                if(out_valid[lane] !== 1'b1 || out_cw[2*lane +: 2] !== c % 3 || out_ok[lane] !== ok || (^out_bits[27*lane +: 27]) === 1'bx) begin
                    $display("=============================================================");
                    $display("    [ERROR] lane %0d, codeword %0d, column %0d: valid %b, cw %0d, ok %b, bits %b", lane, c, m,
                        out_valid[lane], out_cw[2*lane +: 2], out_ok[lane], out_bits[27*lane +: 27]);
                    $display("=============================================================");
                    $fatal();
                end
                bits[27*m +: 27] = out_bits[27*lane +: 27];
            end

            if(symbol_end.size() <= c / 3) begin
                $display("=============================================================");
                $display("    [ERROR] lane %0d, codeword %0d comes before its symbol is complete", lane, c);
                $display("=============================================================");
                $fatal();
            end

            latency = cycle - symbol_end[c / 3];
            if(latency > latency_max) latency_max = latency;
            if(latency > LATENCY_MAX) begin
                $display("=============================================================");
                $display("    [ERROR] lane %0d, codeword %0d: latency is %0d cycles, the limit is %0d cycles", lane, c, latency, LATENCY_MAX);
                $display("=============================================================");
                $fatal();
            end

            gold = INFO[c / 3 * 6 + 3 * lane + c % 3];
            if(bits !== gold) begin
                wrong_cnt++;
                if(ok) undetected_cnt++;
            end
        end
    endtask

    // Some codewords can not be decoded because of the noise, so their number counts
    task automatic end_task();
        repeat(2) @(negedge clk); // the last output is still there at the end of check
        repeat(5000) begin
            @(negedge clk);
            if(out_valid !== 2'b00) begin
                $display("=============================================================");
                $display("    [ERROR] There is an output after the last codeword       ");
                $display("=============================================================");
                $fatal();
            end
        end

        if(wrong_cnt > FER_MAX * INFO.size()) begin
            $display("=============================================================");
            $display("    [ERROR] %0d of %0d codewords are wrong, the limit is %0.1f %%", wrong_cnt, INFO.size(), 100.0 * FER_MAX);
            $display("=============================================================");
            $fatal();
        end

        $display("=============================================================");
        $display("               [SUCCESS] %0d CODEWORDS PASS                  ", INFO.size());
        $display("    Wrong codewords: %0d, %0d of them with out_ok high", wrong_cnt, undetected_cnt);
        $display("    Latency: %0d cycles of 400 MHz = %0.2f us", latency_max, latency_max / 400.0);
        $display("=============================================================");
        $finish;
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

        if({out_valid, out_cw, out_bits, out_ok} !== '0) begin
            $display("=============================================================");
            $display("        [ERROR] The outputs are not 0 after the reset        ");
            $display("=============================================================");
            $fatal();
        end

        load_input_file();
        fork
            driver();
            check(0);
            check(1);
        join
        end_task();
    end

    //=============================================================
    //                 SystemVerilog Assertion
    //=============================================================

    LANE0_ZERO: assert property(
        @(posedge clk_4x) disable iff(!rst_n)
        !out_valid[0] |-> ({out_cw[1:0], out_bits[26:0], out_ok[0]} == '0)
    )
    else $fatal(1, "[ERROR]: Outputs of lane 0 must be 0 when out_valid is low.");

    LANE1_ZERO: assert property(
        @(posedge clk_4x) disable iff(!rst_n)
        !out_valid[1] |-> ({out_cw[3:2], out_bits[53:27], out_ok[1]} == '0)
    )
    else $fatal(1, "[ERROR]: Outputs of lane 1 must be 0 when out_valid is low.");

endmodule
