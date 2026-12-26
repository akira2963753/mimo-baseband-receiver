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
    output logic clk_slow,
    output logic rst_n,
    output logic in_valid,
    output logic [1:0] in_cw,
    output logic [134:0] in_llr, // S3.1, LLR j in [5*j +: 5]

    input in_ready,
    input out_valid,
    input [1:0] out_cw,
    input [26:0] out_bits,
    input out_ok
);

    //=============================================================
    //           Parameters, Integers & Internal Signals
    //=============================================================

    localparam CLK_PERIOD = 0.624;  // 1.6 GHz
    localparam CLK_SLOW_PERIOD = 2.496;  // 400 MHz
    localparam TIMEOUT = 100000000;
    localparam MAX_ITERATION = 12;
    localparam CYCLE_MAX = 2100; // of clk for one codeword, SPEC 7.4
    localparam FER_NUM = 30000; // codewords, with fewer the number of wrong ones says nothing
    localparam real FER_RATIO = 1.14;
    localparam WRONG_MARGIN = 10; // more wrong codewords than this can not be chance, whatever the number of codewords is
    int fd;

    bit [3239:0] LLR [$];
    bit [323:0] INFO [$];

    // Shifts of the base matrix, -1: no block
    localparam int BASE [0:11][0:23] = '{
        '{0, -1, -1, -1, 0, 0, -1, -1, 0, -1, -1, 0, 1, 0, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1},
        '{22, 0, -1, -1, 17, -1, 0, 0, 12, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1, -1, -1, -1},
        '{6, -1, 0, -1, 10, -1, -1, -1, 24, -1, 0, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1, -1, -1},
        '{2, -1, -1, 0, 20, -1, -1, -1, 25, 0, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1, -1},
        '{23, -1, -1, -1, 3, -1, -1, -1, 0, -1, 9, 11, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1},
        '{24, -1, 23, 1, 17, -1, 3, -1, 10, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1},
        '{25, -1, -1, -1, 8, -1, -1, -1, 7, 18, -1, -1, 0, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1},
        '{13, 24, -1, -1, 0, -1, 8, -1, 6, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1},
        '{7, 20, -1, 16, 22, 10, -1, -1, 23, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1, -1},
        '{11, -1, -1, -1, 19, -1, -1, -1, 13, -1, 3, 17, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1},
        '{25, -1, 8, -1, 23, 18, -1, 14, 9, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0},
        '{3, -1, -1, -1, 16, -1, -1, 2, 25, 5, -1, -1, 1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0}
    };

    //=============================================================
    //                        Clock & Reset
    //=============================================================

    always #(CLK_PERIOD / 2.0) clk = ~clk;

    always #(CLK_SLOW_PERIOD / 2.0) clk_slow = ~clk_slow;

    task automatic drive_reset();
        in_valid = 1'b0;
        in_cw = '0;
        in_llr = '0;

        rst_n = 1'b1;
        force clk = 1'b0;
        force clk_slow = 1'b0;
        #20 rst_n = 1'b0;
        #20 rst_n = 1'b1;
        release clk;
        release clk_slow;
        @(negedge clk);
    endtask

    //=============================================================
    //                     Input Loading Task
    //=============================================================

    task load_input_file();
        bit [3563:0] word;

        fd = $fopen("../00_TESTBED/src/llr.hex", "r");
        if(fd == 0) begin
            $display("=============================================================");
            $display("  [ERROR] Cannot open llr.hex, run 01_sw/gen/gen_ldpc.py     ");
            $display("=============================================================");
            $fatal();
        end

        while($fscanf(fd, "%h", word) == 1) begin
            INFO.push_back(word[3563:3240]);
            LLR.push_back(word[3239:0]);
        end

        $fclose(fd);

        $display("=============================================================");
        $display("   [INFO] Input file loading success [Total %0d codewords]   ", LLR.size());
        $display("=============================================================");

    endtask

    //=============================================================
    //                         Driver Task
    //=============================================================

    task automatic drive_idle();
        in_valid = 1'b0;
        in_cw = 'x;
        in_llr = 'x;
    endtask

    // Ten codewords without any gap, then ten with random gaps
    task automatic driver();
        for(int n = 0; n < LLR.size(); n++) begin
            for(int m = 0; m < 24; m++) begin
                @(negedge clk_slow);
                if((n / 10) % 2 == 1 && $urandom_range(0, 3) == 0) begin
                    drive_idle();
                    repeat($urandom_range(1, 20)) @(negedge clk_slow);
                end
                in_valid = 1'b1;
                in_cw = n % 3;
                in_llr = LLR[n][135*m +: 135];
                do @(posedge clk_slow); while(!in_ready);
            end
        end
        @(negedge clk_slow);
        drive_idle();
    endtask

    //=============================================================
    //                          Check Task
    //=============================================================

    task automatic check();
        bit [323:0] info, gold_info;
        bit gold_ok, ok;
        int wrong, gold_wrong, not_ok, gold_not_ok, cycles, cycles_max;

        for(int n = 0; n < LLR.size(); n++) begin
            for(int m = 0; m < 12; m++) begin
                // The 12 outputs of a codeword come without a gap
                do begin
                    @(negedge clk);
                    cycles++;
                    if(m > 0 && out_valid !== 1'b1) begin
                        $display("=============================================================");
                        $display("    [ERROR] codeword %0d: there is a gap before column %0d   ", n, m);
                        $display("=============================================================");
                        $fatal();
                    end
                end while(out_valid !== 1'b1);

                if(m == 0) begin
                    ok = out_ok;
                    if(n > 0 && cycles > cycles_max && (n / 10) % 2 == 0 && n % 10 > 1) cycles_max = cycles;
                    cycles = 0;
                end

                if($isunknown({out_cw, out_bits, out_ok}) || out_cw !== n % 3 || out_ok !== ok) begin
                    $display("=============================================================");
                    $display("    [ERROR] codeword %0d, column %0d: Exp out_cw %0d, out_ok %b, Got %0d, %b", n, m, n % 3, ok, out_cw, out_ok);
                    $display("=============================================================");
                    $fatal();
                end
                info[27*m +: 27] = out_bits;
            end

            if(cycles_max > CYCLE_MAX) begin
                $display("=============================================================");
                $display("    [ERROR] codeword %0d takes %0d cycles, the limit is %0d  ", n, cycles_max, CYCLE_MAX);
                $display("=============================================================");
                $fatal();
            end

            ldpc_gold(LLR[n], gold_info, gold_ok);
            if(gold_info != INFO[n]) gold_wrong++;
            if(info != INFO[n]) wrong++;
            if(!ok) not_ok++;
            if(!gold_ok) gold_not_ok++;

            if(wrong > FER_RATIO * gold_wrong + WRONG_MARGIN || not_ok > FER_RATIO * gold_not_ok + WRONG_MARGIN) begin
                $display("=============================================================");
                $display("    [ERROR] %0d of %0d codewords are wrong, golden %0d       ", wrong, n + 1, gold_wrong);
                $display("    [ERROR] out_ok is low for %0d of them, golden %0d        ", not_ok, gold_not_ok);
                $display("=============================================================");
                $fatal();
            end

            // A decoder can end at another valid codeword than the right one. This is rare, and only fine if golden ends there, too.
            if(ok && info != INFO[n] && info != gold_info) begin
                $display("=============================================================");
                $display("    [ERROR] codeword %0d: out_ok is high, but the bits are wrong", n);
                $display("=============================================================");
                $fatal();
            end
        end

        // Nothing may come after the last codeword
        repeat(5000) begin
            @(negedge clk);
            if(out_valid !== 1'b0) begin
                $display("=============================================================");
                $display("    [ERROR] There is an output after the last codeword       ");
                $display("=============================================================");
                $fatal();
            end
        end

        if(LLR.size() >= FER_NUM && wrong > FER_RATIO * gold_wrong) begin
            $display("=============================================================");
            $display("    [ERROR] %0d codewords are wrong, golden %0d, the limit is %.2f times", wrong, gold_wrong, FER_RATIO);
            $display("=============================================================");
            $fatal();
        end

        $display("=============================================================");
        $display("              [SUCCESS] All %0d CODEWORDS PASS               ", LLR.size());
        $display("        Wrong codewords: %0d, golden: %0d                    ", wrong, gold_wrong);
        $display("        out_ok low:      %0d, golden: %0d                    ", not_ok, gold_not_ok);
        $display("        Longest codeword: %0d cycles                         ", cycles_max);
        if(LLR.size() < FER_NUM) $display("        [INFO] The error rate needs %0d codewords      ", FER_NUM);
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
            check();
        join
        #100;
        $finish;
    end

    //=============================================================
    //                    Golden Model Function
    //=============================================================

    // Floating-point layered normalized min-sum, the same as 01_sw/models/ldpc.py
    function automatic void ldpc_gold(input bit [3239:0] llr, output bit [323:0] info, output bit ok);
        real total [0:647];
        real message [0:11][0:26][0:23];
        real value [0:23];
        real size, smallest, second;
        int position [0:23];
        int index;
        bit sign, odd;

        for(int b = 0; b < 648; b++) total[b] = $signed(llr[5*b +: 5]) / 2.0;

        for(int t = 0; t < MAX_ITERATION; t++) begin
            for(int n = 0; n < 12; n++) begin
                for(int r = 0; r < 27; r++) begin
                    // (1) Subtract the old message, find the two smallest values and the product of the signs
                    smallest = 1.0e9;
                    second = 1.0e9;
                    sign = 1'b0;
                    for(int c = 0; c < 24; c++) begin
                        if(BASE[n][c] < 0) continue;
                        position[c] = 27 * c + (r + BASE[n][c]) % 27;
                        value[c] = total[position[c]] - ((t > 0)? message[n][r][c] : 0.0);
                        size = (value[c] < 0)? -value[c] : value[c];
                        if(value[c] < 0) sign = ~sign;
                        if(size < smallest) begin
                            second = smallest;
                            smallest = size;
                            index = c;
                        end
                        else if(size < second) second = size;
                    end

                    // (2) Add the new message
                    for(int c = 0; c < 24; c++) begin
                        if(BASE[n][c] < 0) continue;
                        size = 0.875 * ((c == index)? second : smallest);
                        message[n][r][c] = (sign ^ (value[c] < 0))? -size : size;
                        total[position[c]] = value[c] + message[n][r][c];
                    end
                end
            end

            // (3) Stop if all checks hold
            ok = 1'b1;
            for(int n = 0; n < 12; n++) begin
                for(int r = 0; r < 27; r++) begin
                    odd = 1'b0;
                    for(int c = 0; c < 24; c++) if(BASE[n][c] >= 0) odd ^= (total[27 * c + (r + BASE[n][c]) % 27] < 0);
                    if(odd) ok = 1'b0;
                end
            end
            if(ok) break;
        end

        for(int b = 0; b < 324; b++) info[b] = (total[b] < 0);
    endfunction

    //=============================================================
    //                   SystemVerilog Assertion
    //=============================================================
    // !== and === also catch an unknown out_valid
    OUTPUT_ZERO: assert property(
        @(posedge clk) disable iff(!rst_n)
        out_valid !== 1'b1 |-> {out_valid, out_cw, out_bits, out_ok} === '0
    )
    else $fatal(1, "[ERROR]: Outputs must be 0 while out_valid is low");

endmodule
